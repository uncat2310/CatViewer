use crate::{
    AppState,
    config::{AtomicBusyGuard, atomic_write_bytes},
    library::Entry,
};
use base64::{Engine, engine::general_purpose::STANDARD};
use reqwest::{Client, Response, StatusCode, redirect::Policy};
use ring::{
    aead,
    rand::{SecureRandom, SystemRandom},
};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, path::Path, sync::atomic::AtomicBool, time::Duration};
use tauri::State;
use url::Url;

const INVALID: &str = "云端同步文件缺失或损坏，已停止同步";
const LIMIT: usize = 8_000_000;
const NET: &str = "连接失败，请检查网络和地址";
static RUNNING: AtomicBool = AtomicBool::new(false);

#[derive(Clone, Default, Serialize, Deserialize, Debug, PartialEq, Eq)]
#[serde(default)]
pub(crate) struct Metadata {
    cover: String,
    category: String,
    language: String,
    rating: String,
    posted: String,
    uploader: String,
    tags: Vec<String>,
}

impl Metadata {
    fn clean(&mut self) {
        if self.cover.len() > 2048
            || !Url::parse(&self.cover).is_ok_and(|url| {
                url.scheme() == "https"
                    && url.username().is_empty()
                    && url.password().is_none()
                    && url.port().is_none()
                    && url.host_str().is_some_and(|host| {
                        matches!(host, "ehgt.org" | "s.exhentai.org") || host.ends_with(".ehgt.org")
                    })
            })
        {
            self.cover.clear();
        }
        if self.rating.len() > 16
            || !self
                .rating
                .parse::<f32>()
                .is_ok_and(|n| (0.0..=5.0).contains(&n))
        {
            self.rating.clear();
        }
        self.category = self.category.chars().take(80).collect();
        self.language = self.language.chars().take(80).collect();
        self.posted = self.posted.chars().take(80).collect();
        self.uploader = self.uploader.chars().take(256).collect();
        self.tags.truncate(256);
        self.tags.retain(|s| s.len() <= 512 && s.contains(':'));
    }

    fn from_gallery(g: &crate::gallery::Gallery) -> Option<Self> {
        let mut meta = Self {
            cover: g.cover.clone().unwrap_or_default(),
            category: g.category.clone(),
            language: g.language.clone(),
            rating: if g.rating > 0.0 {
                g.rating.to_string()
            } else {
                String::new()
            },
            posted: g.posted.clone(),
            uploader: g.uploader.clone(),
            tags: if g.list_tags.is_empty() {
                g.tags.clone()
            } else {
                g.list_tags.iter().map(|t| t.key.clone()).collect()
            },
        };
        meta.clean();
        (!meta.cover.is_empty() || !meta.category.is_empty() || !meta.tags.is_empty())
            .then_some(meta)
    }

    fn fill(&mut self, other: &Self) -> bool {
        let mut changed = false;
        for (field, value) in [
            (&mut self.cover, &other.cover),
            (&mut self.category, &other.category),
            (&mut self.language, &other.language),
            (&mut self.rating, &other.rating),
            (&mut self.posted, &other.posted),
            (&mut self.uploader, &other.uploader),
        ] {
            if field.is_empty() && !value.is_empty() {
                field.clone_from(value);
                changed = true;
            }
        }
        if other.tags.len() > self.tags.len() {
            self.tags.clone_from(&other.tags);
            changed = true;
        }
        changed
    }

    pub(crate) fn apply(&self, g: &mut crate::gallery::Gallery) -> bool {
        let mut changed = false;
        if g.cover.as_deref().is_none_or(str::is_empty) && !self.cover.is_empty() {
            g.cover = Some(self.cover.clone());
            changed = true;
        }
        for (field, value) in [
            (&mut g.category, &self.category),
            (&mut g.language, &self.language),
            (&mut g.posted, &self.posted),
            (&mut g.uploader, &self.uploader),
        ] {
            if field.is_empty() && !value.is_empty() {
                field.clone_from(value);
                changed = true;
            }
        }
        if g.rating <= 0.0
            && let Ok(n) = self.rating.parse::<f32>()
            && n > 0.0
        {
            g.rating = n;
            changed = true;
        }
        if self.tags.len() > g.list_tags.len() && self.tags.len() >= g.tags.len() {
            g.tags.clone_from(&self.tags);
            g.list_tags = self
                .tags
                .iter()
                .filter_map(|key| {
                    let (namespace, name) = key.split_once(':')?;
                    Some(crate::gallery::CatalogTag {
                        key: key.clone(),
                        label: crate::gallery::translated_tag(namespace, name)
                            .unwrap_or_else(|| name.to_owned()),
                        color: None,
                    })
                })
                .collect();
            changed = true;
        }
        changed
    }
}

#[derive(Clone, Serialize, Deserialize, Debug, PartialEq, Eq)]
pub(crate) struct Record {
    pub url: String,
    pub title: String,
    pub pages: usize,
    pub page: usize,
    pub at: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub meta: Option<Metadata>,
}
type Snapshot = BTreeMap<String, Record>;
impl Record {
    pub(crate) fn deletion(url: String, at: u64) -> Self {
        Self {
            url,
            at,
            title: String::new(),
            meta: None,
            page: 0,
            pages: 0,
        }
    }
    pub(crate) fn newer(&self, at: u64, page: usize) -> bool {
        (self.at, self.page == 0, self.page) > (at, page == 0, page)
    }
}
fn compact(map: &mut Snapshot) {
    if let Some(at) = map.get("*").map(|r| r.at) {
        map.retain(|url, r| url == "*" || r.at > at);
    }
}
fn merge(map: &mut Snapshot, mut r: Record) -> Result<bool, String> {
    let mut changed = false;
    if !valid_record(&r) {
        return Err(INVALID.into());
    }
    if r.page == 0 {
        r.meta = None;
    }
    if let Some(old) = map.get_mut(&r.url) {
        if r.newer(old.at, old.page) {
            std::mem::swap(old, &mut r);
            changed = true;
        }
        if old.page > 0 && r.page > 0 {
            if old.pages == 0 && r.pages > 0 {
                old.pages = r.pages;
                changed = true;
            }
            if let Some(extra) = r.meta {
                if let Some(meta) = &mut old.meta {
                    changed |= meta.fill(&extra);
                } else {
                    old.meta = Some(extra);
                    changed = true;
                }
            }
        }
    } else {
        map.insert(r.url.clone(), r);
        changed = true;
    }
    Ok(changed)
}
fn valid_record(r: &Record) -> bool {
    static URL: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| {
        regex::Regex::new(
            r"^https://(?:e-hentai|exhentai)\.org/g/[1-9][0-9]{0,14}/[0-9a-fA-F]{10}/$",
        )
        .unwrap()
    });
    if r.page == 0 {
        return (r.url == "*" || URL.is_match(&r.url))
            && r.title.is_empty()
            && r.pages == 0
            && (1..=32_503_680_000_000).contains(&r.at);
    }
    URL.is_match(&r.url)
        && r.title.len() <= 4096
        && r.pages <= 100_000
        && (1..=100_000).contains(&r.page)
        && (1..=32_503_680_000_000).contains(&r.at)
}
pub(crate) fn local(entries: &[Entry]) -> Snapshot {
    let mut map = Snapshot::new();
    for e in entries.iter().filter(|e| e.page > 0) {
        let r = Record {
            url: e.gallery.url.clone(),
            title: e.gallery.title.chars().take(600).collect(),
            page: e.page,
            pages: if e.total > 0 {
                e.total
            } else {
                e.gallery.pages
            },
            at: e.visited,
            meta: Metadata::from_gallery(&e.gallery),
        };
        if valid_record(&r) {
            map.insert(r.url.clone(), r);
        }
    }
    map
}
fn random<const N: usize>() -> Result<[u8; N], String> {
    let mut bytes = [0; N];
    SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| "无法生成随机密钥")?;
    Ok(bytes)
}
fn aes(secret: &str) -> Result<aead::LessSafeKey, String> {
    let raw = STANDARD.decode(secret).map_err(|_| INVALID)?;
    aead::UnboundKey::new(&aead::AES_256_GCM, &raw)
        .map(aead::LessSafeKey::new)
        .map_err(|_| INVALID.into())
}
fn encode(map: &Snapshot, key: &aead::LessSafeKey) -> Result<String, String> {
    let iv = random::<12>()?;
    let mut buf = serde_json::to_vec(&map.values().collect::<Vec<_>>()).map_err(|_| INVALID)?;
    key.seal_in_place_append_tag(
        aead::Nonce::assume_unique_for_key(iv),
        aead::Aad::empty(),
        &mut buf,
    )
    .map_err(|_| "加密失败")?;
    // A 12-byte IV ends on a base64 block boundary. Append without a combined payload copy.
    let mut out = String::with_capacity(20 + buf.len().div_ceil(3) * 4);
    out.push_str("CV3.");
    STANDARD.encode_string(iv, &mut out);
    STANDARD.encode_string(buf, &mut out);
    if out.len() > LIMIT {
        return Err("记录过多，已停止同步以免截断".into());
    }
    Ok(out)
}
fn decode(data: &str, key: &aead::LessSafeKey, into: &mut Snapshot) -> Result<(), String> {
    if data.len() > LIMIT {
        return Err(INVALID.into());
    }
    let mut bytes = STANDARD
        .decode(data.strip_prefix("CV3.").ok_or(INVALID)?)
        .map_err(|_| INVALID)?;
    if bytes.len() < 28 {
        return Err(INVALID.into());
    }
    let (iv, msg) = bytes.split_at_mut(12);
    let nonce = aead::Nonce::try_assume_unique_for_key(iv).map_err(|_| INVALID)?;
    let plain = key
        .open_in_place(nonce, aead::Aad::empty(), msg)
        .map_err(|_| INVALID)?;
    for mut r in serde_json::from_slice::<Vec<Record>>(plain).map_err(|_| INVALID)? {
        if let Some(m) = &mut r.meta {
            m.clean();
        }
        merge(into, r)?;
    }
    Ok(())
}

#[derive(Clone, Default, Serialize, Deserialize)]
pub(crate) struct Profile {
    auto: bool,
    address: String,
    user: String,
    token: String,
    #[serde(default)]
    device: String,
}
fn check(status: StatusCode) -> Result<(), String> {
    match status.as_u16() {
        200..=299 => Ok(()),
        401 | 403 => Err("认证失败，请检查账号与应用密码".into()),
        409 | 412 => Err("其他设备已更新，请重新同步".into()),
        _ => Err(format!(
            "同步服务返回 {}，请检查地址和权限",
            status.as_u16()
        )),
    }
}
async fn body(mut resp: Response) -> Result<String, String> {
    check(resp.status())?;
    let mut all = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(|_| NET)? {
        if all.len() + chunk.len() > 10_000_000 {
            return Err(INVALID.into());
        }
        all.extend_from_slice(&chunk);
    }
    String::from_utf8(all).map_err(|_| INVALID.into())
}
fn dav_url(raw: &str) -> Result<Url, String> {
    let mut url = Url::parse(raw).map_err(|_| "请输入 HTTPS 目录地址")?;
    if url.scheme() != "https"
        || url.host().is_none()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return Err("请输入不含凭据和参数的 HTTPS 目录地址".into());
    }
    url.path_segments_mut().map_err(|_| NET)?.pop_if_empty();
    if !url
        .path()
        .rsplit('/')
        .next()
        .is_some_and(|s| s.eq_ignore_ascii_case("CatViewer"))
    {
        url.path_segments_mut().map_err(|_| NET)?.push("CatViewer");
    }
    url.path_segments_mut().map_err(|_| NET)?.push("");
    Ok(url)
}

async fn exchange(p: &mut Profile, local: Snapshot) -> Result<Snapshot, String> {
    if p.token.trim().is_empty() {
        return Err("请填写应用密码".into());
    }
    let client = Client::builder()
        .redirect(Policy::none())
        .https_only(true)
        .timeout(Duration::from_secs(35))
        .user_agent("CatViewer")
        .build()
        .map_err(|_| NET)?;
    let mut remote = Snapshot::new();
    let mut own = Snapshot::new();
    let endpoint = dav_url(&p.address)?;
    if p.device.len() != 32 || !p.device.bytes().all(|b| b.is_ascii_hexdigit()) {
        p.device = format!("{:032x}", u128::from_be_bytes(random()?));
    }
    let mut tag = None;
    if p.user.trim().is_empty() || p.user.contains(':') {
        return Err("请检查 WebDAV 用户名".into());
    }
    let get = || {
        client
            .request(
                reqwest::Method::from_bytes(b"PROPFIND").unwrap(),
                endpoint.clone(),
            )
            .header("Depth", "1")
            .basic_auth(&p.user, Some(&p.token))
            .send()
    };
    let mut res = get().await.map_err(|_| NET)?;
    if matches!(res.status().as_u16(), 404 | 409) {
        let dir = endpoint.clone();
        let status = client
            .request(reqwest::Method::from_bytes(b"MKCOL").unwrap(), dir)
            .basic_auth(&p.user, Some(&p.token))
            .send()
            .await
            .map_err(|_| NET)?
            .status();
        if !matches!(status.as_u16(), 405 | 409 | 403) {
            check(status)?
        }
        res = get().await.map_err(|_| NET)?;
    }
    if res.status().as_u16() != 207 {
        check(res.status())?;
        return Err("请使用 WebDAV 目录".into());
    }
    let xml = body(res).await?;
    if !xml.contains("multistatus") {
        return Err(INVALID.into());
    }
    // Some servers acknowledge simultaneous conditional writes to one URL.
    // Each install owns its file. Never follow server-provided absolute URLs.
    let pattern =
        regex::Regex::new(r"(?:/|>)(cv3-[a-f0-9]{32}(?:[.]key|-[a-f0-9]{32}[.]txt))<").unwrap();
    let names: std::collections::BTreeSet<_> = pattern
        .captures_iter(&xml)
        .map(|m| m[1].to_owned())
        .collect();
    let files: Vec<_> = names.iter().filter(|n| n.ends_with(".txt")).collect();
    if files.len() > 64 || names.len() - files.len() > 64 {
        return Err("同步设备过多".into());
    }
    let request = |method: reqwest::Method, name: &str| -> Result<_, String> {
        Ok(client
            .request(method, endpoint.join(name).map_err(|_| NET)?)
            .basic_auth(&p.user, Some(&p.token)))
    };
    // Concurrent first writers use distinct key IDs. Always read every namespace.
    let mut keys = BTreeMap::new();
    for name in names.iter().filter(|n| n.ends_with(".key")) {
        let res = request(reqwest::Method::GET, name)?
            .send()
            .await
            .map_err(|_| NET)?;
        keys.insert(name[..36].to_owned(), aes(&body(res).await?)?);
    }
    if names.is_empty() {
        let id = format!("cv3-{:032x}", u128::from_be_bytes(random()?));
        let secret = STANDARD.encode(random::<32>()?);
        let res = request(reqwest::Method::PUT, &format!("{id}.key"))?
            .header("Content-Type", "text/plain")
            .header("If-None-Match", "*")
            .body(secret.clone())
            .send()
            .await
            .map_err(|_| NET)?;
        check(res.status())?;
        keys.insert(id, aes(&secret)?);
    }
    let suffix = format!("-{}.txt", p.device.to_ascii_lowercase());
    let id = files
        .iter()
        .find(|name| name.ends_with(&suffix))
        .map(|name| &name[..36])
        .or_else(|| keys.keys().next().map(String::as_str))
        .ok_or(INVALID)?;
    let key = keys.get(id).ok_or(INVALID)?;
    let filename = format!("{id}{suffix}");
    for name in &files {
        let file_key = keys.get(&name[..36]).ok_or(INVALID)?;
        let file = request(reqwest::Method::GET, name)?
            .send()
            .await
            .map_err(|_| NET)?;
        check(file.status())?;
        if **name == filename {
            tag = file.headers().get("etag").cloned();
            if tag.is_none() {
                return Err("WebDAV 缺少 ETag".into());
            }
        }
        if **name == filename {
            decode(&body(file).await?, file_key, &mut own)?;
            for r in own.values() {
                merge(&mut remote, r.clone())?;
            }
        } else {
            decode(&body(file).await?, file_key, &mut remote)?;
        }
    }
    compact(&mut remote);
    // Merge in place. Never rewrite just because a stale local read predates a clear.
    let mut merged = remote;
    let cutoff = merged.get("*").map_or(0, |r| r.at);
    let mut changed = false;
    for r in local.into_values() {
        if r.at > cutoff {
            changed |= merge(&mut merged, r)?;
        }
    }
    compact(&mut merged);
    if changed || files.is_empty() || (tag.is_some() && own != merged) {
        if tag.is_none() && files.len() >= 64 {
            return Err("同步设备过多".into());
        }
        let data = encode(&merged, key)?;
        let req = request(reqwest::Method::PUT, &filename)?.header("Content-Type", "text/plain");
        let req = match tag {
            Some(t) => req.header("If-Match", t),
            None => req.header("If-None-Match", "*"),
        };
        check(req.body(data).send().await.map_err(|_| NET)?.status())?;
    }
    Ok(merged)
}

#[cfg(windows)]
fn protect(data: &[u8], encrypt: bool) -> Result<Vec<u8>, String> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::{
        Foundation::LocalFree,
        Security::Cryptography::{
            CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptProtectData, CryptUnprotectData,
        },
    };
    let input = CRYPT_INTEGER_BLOB {
        cbData: data.len() as u32,
        pbData: data.as_ptr().cast_mut(),
    };
    let mut out = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: null_mut(),
    };
    // DPAPI owns the returned allocation until LocalFree. No user prompts on a worker thread.
    unsafe {
        let ok = if encrypt {
            CryptProtectData(
                &input,
                null(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        } else {
            CryptUnprotectData(
                &input,
                null_mut(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 || out.pbData.is_null() {
            return Err("Windows 无法解密或保存同步设置".into());
        }
        let bytes = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
        LocalFree(out.pbData.cast());
        Ok(bytes)
    }
}
#[cfg(not(windows))]
fn protect(_: &[u8], _: bool) -> Result<Vec<u8>, String> {
    Err("需使用 Windows 凭据保护".into())
}

fn path(base: &Path) -> std::path::PathBuf {
    base.join("history-sync.dpapi")
}
#[derive(Deserialize, Serialize)]
struct Saved {
    #[serde(flatten)]
    profile: Profile,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    removed: BTreeMap<String, u64>,
}
static PROFILE_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
fn restored(data: &[u8]) -> Result<Option<Saved>, String> {
    let raw: serde_json::Value = serde_json::from_slice(data).map_err(|_| "无法读取同步设置")?;
    if raw["gist"] == true {
        return Ok(None);
    }
    serde_json::from_value(raw)
        .map(Some)
        .map_err(|_| "无法读取同步设置".into())
}
#[tauri::command]
pub(crate) fn history_profile(state: State<'_, AppState>) -> Result<Option<Profile>, String> {
    Ok(load_profile(&path(&state.data_dir))?.map(|p| p.profile))
}
fn load_profile(file: &Path) -> Result<Option<Saved>, String> {
    match std::fs::read(file) {
        Ok(data) => restored(&protect(&data, false)?),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err("无法读取同步设置".into()),
    }
}
#[tauri::command]
pub(crate) fn history_auto(state: State<'_, AppState>, enabled: bool) -> Result<(), String> {
    let _guard = AtomicBusyGuard::try_acquire(&RUNNING).ok_or("正在同步，请稍后再试")?;
    let file = path(&state.data_dir);
    let _lock = PROFILE_LOCK.lock().map_err(|_| INVALID)?;
    let mut p = load_profile(&file)?.ok_or("请先连接")?;
    p.profile.auto = enabled;
    save_profile(&file, &p)
}
fn save_profile(file: &Path, p: &Saved) -> Result<(), String> {
    let data = protect(&serde_json::to_vec(p).map_err(|_| INVALID)?, true)?;
    atomic_write_bytes(file, &data).map_err(|_| "无法保存同步设置".into())
}

// Persist offline removals with the protected profile, never in the UI payload.
pub(crate) fn deleting<T>(
    base: &Path,
    url: &str,
    action: impl FnOnce() -> Result<T, String>,
) -> Result<T, String> {
    let _lock = PROFILE_LOCK.lock().map_err(|_| INVALID)?;
    let file = path(base);
    let Some(mut p) = load_profile(&file)? else {
        return action();
    };
    let at = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| INVALID)?
        .as_millis() as u64;
    if !valid_record(&Record::deletion(url.into(), at)) {
        return Err(INVALID.into());
    }
    let result = action()?;
    if url == "*" {
        p.removed.clear();
    }
    p.removed.insert(url.into(), at);
    save_profile(&file, &p)?;
    Ok(result)
}

#[tauri::command]
pub(crate) async fn history_sync(
    state: State<'_, AppState>,
    mut profile: Option<Profile>,
    automatic: bool,
) -> Result<Option<Profile>, String> {
    let _guard = AtomicBusyGuard::try_acquire(&RUNNING).ok_or("正在同步")?;
    let file = path(&state.data_dir);
    let saved = load_profile(&file)?;
    if automatic {
        profile = saved.as_ref().map(|s| s.profile.clone());
        if !profile.as_ref().is_some_and(|p| p.auto) {
            return Ok(None);
        }
    }
    let Some(p) = profile.as_mut() else {
        let _lock = PROFILE_LOCK.lock().map_err(|_| INVALID)?;
        if file.exists() {
            std::fs::remove_file(file).map_err(|_| "无法移除同步设置")?
        }
        return Ok(None);
    };
    let before = state.library.list()?;
    let mut records = local(&before);
    if let Some(old) = &saved {
        if p.user == old.profile.user && dav_url(&p.address)? == dav_url(&old.profile.address)? {
            p.device.clone_from(&old.profile.device);
            for (url, at) in &old.removed {
                merge(&mut records, Record::deletion(url.clone(), *at))?;
            }
        } else {
            p.device.clear();
        }
    }
    let mut merged = exchange(p, records).await?;
    let _lock = PROFILE_LOCK.lock().map_err(|_| INVALID)?;
    if load_profile(&file)?.as_ref().map(|s| &s.removed) != saved.as_ref().map(|s| &s.removed) {
        return Err("本机记录有更新，请稍后重新同步".into());
    }
    let cutoff = merged.remove("*").map_or(0, |r| r.at);
    let changed = state
        .library
        .apply_sync(merged.into_values(), &before, cutoff)?;
    if !automatic || saved.is_some_and(|s| !s.removed.is_empty()) {
        save_profile(
            &file,
            &Saved {
                profile: p.clone(),
                removed: BTreeMap::new(),
            },
        )?;
    }
    if automatic {
        return Ok(changed.then(Profile::default));
    }
    Ok(profile)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture(page: usize, at: u64) -> Record {
        Record {
            url: "https://e-hentai.org/g/123/0123456789/".into(),
            title: "测试 · History".into(),
            pages: 100,
            meta: None,
            page,
            at,
        }
    }
    #[test]
    fn legacy_progress_and_metadata_are_merged_independently() {
        let mut rich = fixture(2, 100);
        rich.meta = Some(Metadata {
            cover: "https://ehgt.org/x.jpg".into(),
            category: "Manga".into(),
            rating: "4.7".into(),
            language: "Chinese".into(),
            tags: vec!["language:chinese".into()],
            ..Default::default()
        });
        let url = rich.url.clone();
        let mut map = Snapshot::new();
        merge(&mut map, fixture(7, 120)).unwrap();
        assert!(merge(&mut map, rich.clone()).unwrap());
        assert!(!merge(&mut map, rich).unwrap());
        assert_eq!(map[&url].page, 7);
        let dir = tempfile::tempdir().unwrap();
        let library = crate::library::Library::open(dir.path().join("library.json")).unwrap();
        library
            .apply_sync([fixture(7, 120)].into_iter(), &[], 0)
            .unwrap();
        let before = library.list().unwrap();
        assert!(
            library
                .apply_sync(map.clone().into_values(), &before, 0)
                .unwrap()
        );
        let local = library.get(&url).unwrap();
        assert_eq!((local.page, local.visited), (7, 120));
        assert_eq!(
            local.gallery.cover.as_deref(),
            Some("https://ehgt.org/x.jpg")
        );
        assert_eq!(local.gallery.list_tags[0].key, "language:chinese");
        assert_eq!(local.gallery.rating, 4.7);
        merge(&mut map, Record::deletion(url.clone(), 120)).unwrap();
        assert!(map[&url].meta.is_none());
        let mut unsafe_meta = Metadata {
            cover: "https://ehgt.org.example.com/x".into(),
            ..Default::default()
        };
        unsafe_meta.clean();
        assert!(unsafe_meta.cover.is_empty());
    }
    #[test]
    fn merge_uses_time_not_furthest_page() {
        let mut m = Snapshot::new();
        for r in [fixture(44, 1), fixture(12, 2), fixture(36, 1)] {
            merge(&mut m, r).unwrap();
        }
        assert_eq!(m.values().next(), Some(&fixture(12, 2)));
        assert!(!merge(&mut m, fixture(12, 2)).unwrap());
        assert!(!merge(&mut m, fixture(99, 1)).unwrap());
        assert!(merge(&mut m, fixture(0, 3)).is_err());
        assert!(dav_url("http://example.org/").is_err());
        assert_eq!(
            dav_url("https://example.org/dav/CatViewer/")
                .unwrap()
                .path(),
            "/dav/CatViewer/"
        );
    }
    #[test]
    fn deletion_beats_stale_devices_but_not_a_new_read() {
        let mut m = Snapshot::new();
        let book = fixture(10, 20);
        let url = book.url.clone();
        for event in [
            book.clone(),
            Record::deletion(url.clone(), 20),
            book,
            fixture(44, 19),
        ] {
            merge(&mut m, event).unwrap();
        }
        assert_eq!(m[&url].page, 0);
        merge(&mut m, fixture(2, 21)).unwrap();
        assert_eq!(m[&url].page, 2);
        merge(&mut m, Record::deletion("*".into(), 22)).unwrap();
        compact(&mut m);
        assert_eq!(m.len(), 1);
        merge(&mut m, fixture(1, 23)).unwrap();
        compact(&mut m);
        assert_eq!(m[&url].page, 1);
    }
    #[test]
    fn only_restore_webdav() {
        let mut profile = serde_json::json!({"gist": true, "key":"old", "address":"https://example.org/dav/", "user":"reader", "auto":true,"token":"one"});
        assert!(
            restored(&serde_json::to_vec(&profile).unwrap())
                .unwrap()
                .is_none()
        );
        profile["gist"] = false.into();
        let mut p = restored(&serde_json::to_vec(&profile).unwrap())
            .unwrap()
            .unwrap()
            .profile;
        let directory = dav_url(&p.address).unwrap();
        p.token = "two".into();
        assert_eq!(dav_url(&p.address).unwrap(), directory);
        let saved = serde_json::to_value(p).unwrap();
        assert!(saved.get("key").is_none() && saved.get("gist").is_none());
    }
    #[test]
    fn authentication_and_tamper() {
        let mut fixture_map = Snapshot::new();
        decode("CV3.AAECAwQFBgcICQoLHHn0breJ4CGvKeP/wZpCQqyzqlyVFSsdUUmK93pGZ50wIp3Tn/Agq0CRSdqwvgcawnsU5C66xvgFtWxwYJeAnJUe6lijsEEEb3aQWtujLJhZ7axATFJkRN+c6u5CwY69+8hp1pRx+CqsLEPvA/4e4x6ytkYBNDS/M5lo5A==",&aes(&STANDARD.encode((0..32).collect::<Vec<u8>>())).unwrap(),&mut fixture_map).unwrap();
        assert_eq!(fixture_map.values().next().unwrap().page, 17);
        let mut m = Snapshot::new();
        merge(&mut m, fixture(8, 12)).unwrap();
        let key = aes(&STANDARD.encode([4; 32])).unwrap();
        let data = encode(&m, &key).unwrap();
        let mut new = Snapshot::new();
        assert!(decode(&data, &aes(&STANDARD.encode([5; 32])).unwrap(), &mut new,).is_err());
        decode(&data, &key, &mut new).unwrap();
        assert_eq!(new, m);
        assert_ne!(encode(&m, &key).unwrap(), data);
    }
    #[tokio::test]
    #[ignore = "requires an explicitly configured disposable sync target via stdin"]
    async fn disposable_target() {
        use std::io::BufRead;
        let line = std::io::stdin().lock().lines().next().unwrap().unwrap();
        let (mut profile, records): (Profile, Vec<Record>) = serde_json::from_str(&line).unwrap();
        let mut m = Snapshot::new();
        for item in records {
            merge(&mut m, item).unwrap();
        }
        match exchange(&mut profile, m).await {
            Ok(got) => println!("RESULT:{}", got.len()),
            Err(e) => println!("ERROR:{e}"),
        }
    }
}
