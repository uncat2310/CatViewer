mod recovery;
use recovery::{Failure, NetworkChanges};
use crate::{
    config::{ConfigStore, SessionData},
    gallery::{PRIVATE, api_url, detect_image_mime, image_url, site_url},
};
use reqwest::{Client, Proxy, StatusCode, header, redirect};
use serde::Serialize;
use std::{
    sync::{Arc, RwLock},
    time::Duration,
};
use url::Url;

const HTML_LIMIT: usize = 8 * 1024 * 1024;
const IMAGE_LIMIT: usize = 50 * 1024 * 1024;
const USER_AGENT: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36";

#[derive(Clone, Debug, Serialize)]
pub struct ExProbeResult {
    pub status: String, // "unlocked" | "mystery" | "error"
    pub igneous: String,
    pub message: String,
}

fn origin_for(is_private: bool) -> &'static str {
    if is_private {
        "https://exhentai.org"
    } else {
        "https://e-hentai.org"
    }
}

pub(crate) struct Route {
    client: Client,
    proxy: String,
}

pub struct Network {
    config: Arc<ConfigStore>,
    client: RwLock<Arc<Route>>,
    changes: NetworkChanges,
    profile: tokio::sync::Mutex<Option<(String, String, String)>>,
}

impl Network {
    pub fn new(config: Arc<ConfigStore>) -> Result<Self, String> {
        let settings = config.get_settings();
        let mut proxy = settings.proxy_url.trim();
        let client = match build_client_for_proxy(proxy) {
            Ok(c) => c,
            Err(_) if !proxy.is_empty() => {
                eprintln!("Invalid saved proxy configuration, using system settings");
                proxy = "";
                build_client_for_proxy("")?
            }
            Err(e) => return Err(e),
        };
        Ok(Self {
            config,
            client: RwLock::new(Arc::new(Route { client, proxy: proxy.to_owned() })),
            changes: NetworkChanges::listen(),
            profile: tokio::sync::Mutex::new(None),
        })
    }

    pub fn prepare_client(&self, proxy_url: &str) -> Result<Route, String> {
        let proxy = proxy_url.trim().to_owned();
        Ok(Route { client: build_client_for_proxy(&proxy)?, proxy })
    }

    pub fn swap_client(&self, next: Route) -> Result<(), String> {
        let mut guard = self.client.write().map_err(|_| "网络模块锁异常")?;
        *guard = Arc::new(next);
        Ok(())
    }

    fn route(&self) -> Arc<Route> {
        if self.changes.take() {
            let mut route = self.client.write().expect("client rwlock poisoned");
            if let Ok(next) = self.prepare_client(&route.proxy) {
                *route = Arc::new(next);
            }
            return route.clone();
        }
        self.client.read().expect("client rwlock poisoned").clone()
    }

    fn client(&self) -> Client {
        self.route().client.clone()
    }

    async fn site_read(
        &self,
        route: &Route,
        request: reqwest::Request,
        may_retry: &mut bool,
    ) -> Result<reqwest::Response, String> {
        let proxy = !route.proxy.is_empty();
        let backup = may_retry.then(|| request.try_clone()).flatten();
        let error = match route.client.execute(request).await {
            Ok(response) => return Ok(response),
            Err(error) => Failure::from_error(&error),
        };
        let Some(mut next) = backup.filter(|req| error.retry(req)) else {
            return Err(error.message(proxy).into());
        };
        *may_retry = false;
        tokio::time::sleep(Duration::from_millis(250)).await;
        if self.route().proxy != route.proxy {
            return Err("代理设置已更改，请刷新页面。".into());
        }
        *next.timeout_mut() = Some(Duration::from_secs(12));
        recovery::fresh_client(&route.proxy)?
            .execute(next)
            .await
            .map_err(|e| Failure::from_error(&e).message(proxy).into())
    }

    pub fn raw_client(&self) -> Client {
        self.client()
    }

    pub fn session(&self) -> SessionData {
        self.config.get_session()
    }

    #[allow(clippy::too_many_arguments)]
    pub(crate) async fn send_with_redirects<V, B, E>(
        &self,
        mut url: Url,
        max_hops: usize,
        site_read: bool,
        validate: V,
        build_req: B,
        map_send_err: E,
        redirect_invalid_msg: &str,
        too_many_redirects_msg: &str,
    ) -> Result<reqwest::Response, String>
    where
        V: Fn(&Url) -> Result<(), String>,
        B: Fn(&Client, &Url) -> Result<reqwest::RequestBuilder, String>,
        E: Fn(reqwest::Error) -> String,
    {
        let route = self.route();
        let mut may_retry = site_read;
        for _ in 0..max_hops {
            validate(&url)?;
            let request = build_req(&route.client, &url)?;
            let resp = if site_read && site_url(&url) {
                self.site_read(&route, request.build().map_err(&map_send_err)?, &mut may_retry).await?
            } else {
                request.send().await.map_err(&map_send_err)?
            };
            if matches!(
                resp.status(),
                StatusCode::MOVED_PERMANENTLY
                    | StatusCode::FOUND
                    | StatusCode::SEE_OTHER
                    | StatusCode::TEMPORARY_REDIRECT
                    | StatusCode::PERMANENT_REDIRECT
            ) {
                let loc = resp
                    .headers()
                    .get(header::LOCATION)
                    .and_then(|v| v.to_str().ok())
                    .ok_or(redirect_invalid_msg)?;
                url = url.join(loc).map_err(|_| redirect_invalid_msg)?;
                continue;
            }
            return Ok(resp);
        }
        Err(too_many_redirects_msg.into())
    }

    // A login may authenticate favorites but still lack the site's settings cookie.
    // Coalesce concurrent lookups and keep the issued key out of the settings file.
    pub(crate) async fn with_profile(&self, auth: &mut SessionData) -> Result<(), String> {
        if !auth.is_logged_in() || !auth.sk.is_empty() {
            return Ok(());
        }
        let mut cached = self.profile.lock().await;
        if let Some((member, hash, key)) = cached.as_ref()
            && member == &auth.ipb_member_id && hash == &auth.ipb_pass_hash
        {
            auth.sk.clone_from(key);
            return Ok(());
        }
        let route = self.route();
        let request = route.client.get("https://e-hentai.org/home.php")
            .timeout(Duration::from_secs(12))
            .header(header::COOKIE, auth.cookie_header_for(false, false))
            .build().map_err(|_| "无法创建站点设置请求。")?;
        let mut may_retry = true;
        let response = self.site_read(&route, request, &mut may_retry).await?;
        let key = response.headers().get_all(header::SET_COOKIE).iter().find_map(|raw| {
            let value = raw.to_str().ok()?.split(';').next()?.trim().strip_prefix("sk=")?;
            (response.status().is_success() && (1..=256).contains(&value.len())
                && value.bytes().all(|c| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'-')))
                .then(|| value.to_owned())
        }).ok_or("未能载入账号设置，请检查网络或重新登录。")?;
        auth.sk.clone_from(&key);
        *cached = Some((auth.ipb_member_id.clone(), auth.ipb_pass_hash.clone(), key));
        Ok(())
    }

    pub async fn html(&self, url: Url) -> Result<String, String> {
        let bytes = self
            .get_bytes(url, false, None, Duration::from_secs(15), None)
            .await?;
        Ok(String::from_utf8_lossy(&bytes).into_owned())
    }

    pub async fn post_form(
        &self,
        url: Url,
        form_pairs: &[(&str, &str)],
        referer: Option<&Url>,
        action_name: &str,
    ) -> Result<String, String> {
        if !site_url(&url) {
            return Err("不支持的站点请求地址。".into());
        }
        let session = self.session();
        if !session.is_logged_in() {
            return Err(format!(
                "{action_name}需要先登录 E-Hentai 账号，请前往「账号与设置」登录。"
            ));
        }
        let is_private = url.host_str() == Some(PRIVATE);
        if is_private && !session.has_valid_igneous() {
            return Err("里站需要有效的 igneous 通行证。".into());
        }
        let origin = origin_for(is_private);
        let encoded: String = url::form_urlencoded::Serializer::new(String::new())
            .extend_pairs(form_pairs.iter().copied())
            .finish();

        let mut req = self
            .client()
            .post(url.clone())
            .timeout(Duration::from_secs(15))
            .header(header::ORIGIN, origin)
            .header(header::CONTENT_TYPE, "application/x-www-form-urlencoded")
            .header(
                header::ACCEPT,
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            )
            .header(header::COOKIE, session.cookie_header_for(is_private, is_private))
            .body(encoded);

        if let Some(ref_url) = referer.filter(|s| site_url(s)) {
            req = req.header(header::REFERER, ref_url.as_str());
        }

        let resp = req.send().await.map_err(|e| {
            if e.is_timeout() {
                format!("{action_name}提交超时，请重试。")
            } else {
                format!("{action_name}提交失败：{e}")
            }
        })?;
        // These writes are always verified by a fresh GET. Never replay the POST on redirect.
        if matches!(resp.status().as_u16(), 302 | 303)
            && form_pairs.iter().any(|(key, _)| matches!(*key, "commenttext_new" | "favorite_0"))
        {
            return Ok(String::new());
        }
        if !resp.status().is_success() {
            return Err(format!(
                "站点返回 HTTP {}，{action_name}失败。",
                resp.status().as_u16()
            ));
        }
        resp.text()
            .await
            .map_err(|e| format!("读取站点响应失败：{e}"))
    }

    pub async fn picture(
        &self,
        url: Url,
        referer: Option<&Url>,
    ) -> Result<(Vec<u8>, &'static str), String> {
        self.picture_with_timeout(url, referer, Duration::from_secs(12))
            .await
    }

    pub async fn picture_with_timeout(
        &self,
        url: Url,
        referer: Option<&Url>,
        timeout: Duration,
    ) -> Result<(Vec<u8>, &'static str), String> {
        let bytes = self.get_bytes(url, true, referer, timeout, None).await?;
        Self::checked_picture(bytes)
    }

    /// A large original can take longer than the stall budget even on a healthy
    /// connection. Limit time to headers and between chunks, with a hard ceiling.
    pub async fn reader_original(
        &self,
        url: Url,
        referer: &Url,
    ) -> Result<(Vec<u8>, &'static str), String> {
        let bytes = self
            .get_bytes(url, true, Some(referer), Duration::from_secs(45), Some(Duration::from_secs(8)))
            .await?;
        Self::checked_picture(bytes)
    }

    fn checked_picture(bytes: Vec<u8>) -> Result<(Vec<u8>, &'static str), String> {
        let mime = detect_image_mime(&bytes).ok_or_else(|| {
            let snippet = String::from_utf8_lossy(&bytes[..bytes.len().min(4096)]).to_ascii_lowercase();
            if snippet.contains("509")
                || snippet.contains("reached the limit")
                || snippet.contains("image limit")
                || snippet.contains("temporarily banned")
                || snippet.contains("insufficient gp")
            {
                return "已触发图片配额上限或原图限流（509/配额不足），请在设置中查看实时配额或更换代理节点。".to_string();
            }
            if snippet.contains("flood") || snippet.contains("too many requests") {
                return "触发站点频率限制（429），正在自动退避重试。".to_string();
            }
            "图床返回的数据不是有效图片（节点可能异常或限流），正在尝试换源重载。".to_string()
        })?;
        Ok((bytes, mime))
    }

    pub async fn stream_archive_to_file<F>(
        &self,
        url: Url,
        dest_part: &std::path::Path,
        mut on_progress: F,
    ) -> Result<u64, String>
    where
        F: FnMut(u64, u64),
    {
        use tokio::io::AsyncWriteExt;
        const MAX_ARCHIVE_BYTES: u64 = 2 * 1024 * 1024 * 1024; // 2 GiB safety ceiling

        let session = self.session();
        let mut resp = self
            .send_with_redirects(
                url,
                7,
                false,
                |u| {
                    image_url(u)
                        .then_some(())
                        .ok_or_else(|| format!("归档下载地址不受支持：{}", u.host_str().unwrap_or("")))
                },
                |client, u| {
                    let mut req = client
                        .get(u.clone())
                        .timeout(Duration::from_secs(600))
                        .header(header::ACCEPT, "application/zip,application/octet-stream,*/*");
                    if u.host_str() == Some(PRIVATE) && session.has_valid_igneous() {
                        req = req.header(header::COOKIE, session.cookie_header_for(true, true));
                    } else if site_url(u) {
                        req = req.header(header::COOKIE, session.cookie_header_for(false, false));
                    }
                    Ok(req)
                },
                |e| {
                    if e.is_timeout() {
                        "连接官方归档服务器超时，请重试。".to_string()
                    } else {
                        format!("连接官方归档服务器失败：{e}")
                    }
                },
                "归档服务器返回了无效的重定向地址。",
                "官方归档重定向次数过多。",
            )
            .await?;

        if !resp.status().is_success() {
            return Err(format!(
                "官方归档服务器返回 HTTP {}。",
                resp.status().as_u16()
            ));
        }
        let total = resp.content_length().unwrap_or(0);
        if total > MAX_ARCHIVE_BYTES {
            return Err("归档文件超过 2 GB 安全上限。".into());
        }

        let mut file = tokio::fs::File::create(dest_part)
            .await
            .map_err(|e| format!("无法创建目标文件：{e}"))?;

        let mut downloaded: u64 = 0;
        let mut header_sig = [0u8; 4];
        let mut header_filled = 0usize;
        on_progress(0, total);

        while let Some(chunk) = resp
            .chunk()
            .await
            .map_err(|e| format!("下载官方归档中断：{e}"))?
        {
            if header_filled < 4 {
                let take = (4 - header_filled).min(chunk.len());
                header_sig[header_filled..header_filled + take].copy_from_slice(&chunk[..take]);
                header_filled += take;
            }
            downloaded = downloaded.saturating_add(chunk.len() as u64);
            if downloaded > MAX_ARCHIVE_BYTES {
                drop(file);
                let _ = tokio::fs::remove_file(dest_part).await;
                return Err("归档文件超过 2 GB 安全上限。".into());
            }
            file.write_all(&chunk)
                .await
                .map_err(|e| format!("写入归档文件失败：{e}"))?;
            on_progress(downloaded, total);
        }

        file.flush()
            .await
            .map_err(|e| format!("刷新归档文件失败：{e}"))?;
        drop(file);

        if downloaded < 22 || &header_sig != b"PK\x03\x04" {
            let _ = tokio::fs::remove_file(dest_part).await;
            return Err("服务器返回的内容不是有效的 ZIP 归档包（链接可能已过期或节点异常），请重试。".into());
        }

        Ok(downloaded)
    }

    pub async fn showpage_api(
        &self,
        is_private: bool,
        gid: u64,
        page: usize,
        imgkey: &str,
        showkey: &str,
        referer: Option<&Url>,
    ) -> Result<String, String> {
        let endpoint = api_url(is_private);
        let mut session = self.session();
        if is_private && !session.has_valid_igneous() {
            return Err("里站需要有效的 igneous 通行证。".into());
        }
        self.with_profile(&mut session).await?;
        let body = serde_json::json!({
            "method": "showpage",
            "gid": gid,
            "page": page,
            "imgkey": imgkey,
            "showkey": showkey,
        });
        let origin = origin_for(is_private);
        let mut req = self
            .client()
            .post(endpoint)
            .header(header::ORIGIN, origin)
            .header(header::CONTENT_TYPE, "application/json")
            .json(&body);

        if let Some(ref_url) = referer {
            req = req.header(header::REFERER, ref_url.as_str());
        }
        let cookie = session.cookie_header_for(is_private, true);
        if !cookie.is_empty() {
            req = req.header(header::COOKIE, cookie);
        }

        let resp = req
            .timeout(Duration::from_secs(15))
            .send()
            .await
            .map_err(|e| {
                if e.is_timeout() {
                    "showpage API 超时".to_string()
                } else {
                    format!("showpage API 请求失败：{e}")
                }
            })?;
        if !resp.status().is_success() {
            return Err(format!("showpage API 返回 HTTP {}", resp.status().as_u16()));
        }
        resp.text()
            .await
            .map_err(|e| format!("读取 showpage API 响应失败：{e}"))
    }

    /// Sends a clean request to https://exhentai.org/ with ONLY ipb_member_id + ipb_pass_hash
    /// (never sending stale igneous=mystery) to fetch a fresh valid igneous cookie.
    pub async fn probe_exhentai_igneous(&self, session: &SessionData) -> ExProbeResult {
        if !session.is_logged_in() {
            return ExProbeResult {
                status: "none".into(),
                igneous: String::new(),
                message: "尚未登录表站账号，请先登录 E-Hentai 账号。".into(),
            };
        }

        let cookie_header = session.cookie_header_for(true, false);
        let resp = match self
            .client()
            .get("https://exhentai.org/")
            .header(header::COOKIE, cookie_header)
            .header(
                header::ACCEPT,
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            )
            .timeout(Duration::from_secs(20))
            .send()
            .await
        {
            Ok(r) => r,
            Err(e) => {
                return ExProbeResult {
                    status: "error".into(),
                    igneous: String::new(),
                    message: format!("连接里站失败：{e}"),
                };
            }
        };

        let mut extracted_igneous = String::new();
        for hv in resp.headers().get_all(header::SET_COOKIE) {
            if let Ok(s) = hv.to_str()
                && let Some(pair) = s.split(';').next()
                    && let Some((k, v)) = pair.split_once('=')
                        && k.trim().eq_ignore_ascii_case("igneous") {
                            extracted_igneous = v.trim().to_string();
                        }
        }

        let body = resp.text().await.unwrap_or_default();

        if !extracted_igneous.is_empty() && !extracted_igneous.eq_ignore_ascii_case("mystery") {
            return ExProbeResult {
                status: "unlocked".into(),
                igneous: extracted_igneous,
                message: "已自动获取里站通行证 (igneous)，里站已解锁！".into(),
            };
        }

        if extracted_igneous.eq_ignore_ascii_case("mystery") || body.trim().is_empty() {
            return ExProbeResult {
                status: "mystery".into(),
                igneous: "mystery".into(),
                message: "里站返回了 igneous=mystery（白屏）。常见原因：① 当前代理出口 IP 地区/机房被 ExHentai 限制（建议切换欧美/日本住宅或清洁节点后点「刷新里站通行证」）；② 账号注册时间不足 1~2 周尚未获得里站资格。".into(),
            };
        }

        if body.contains("ExHentai.org") && body.contains("itg") {
            return ExProbeResult {
                status: "unlocked".into(),
                igneous: session.igneous.clone(),
                message: "里站访问正常。".into(),
            };
        }

        ExProbeResult {
            status: "error".into(),
            igneous: String::new(),
            message: "未能从里站获取到有效的 igneous，请检查代理节点或重试。".into(),
        }
    }

    async fn get_bytes(
        &self,
        url: Url,
        is_image: bool,
        referer: Option<&Url>,
        timeout: Duration,
        idle: Option<Duration>,
    ) -> Result<Vec<u8>, String> {
        let limit = if is_image { IMAGE_LIMIT } else { HTML_LIMIT };
        let mut session = self.session();
        if !is_image && site_url(&url)
            && (matches!(url.path(), "/" | "/watched" | "/popular" | "/toplist.php")
                || url.path().starts_with("/g/") || url.path().starts_with("/s/"))
        {
            self.with_profile(&mut session).await?;
        }

        let headers = self
            .send_with_redirects(
                url,
                6,
                !is_image,
                |u| {
                    let allowed = if is_image { image_url(u) } else { site_url(u) };
                    allowed
                        .then_some(())
                        .ok_or_else(|| format!("请求地址不受支持：{}", u.host_str().unwrap_or("")))
                },
                |client, u| {
                    let mut request = client.get(u.clone()).timeout(timeout);
                    if let Some(ref_url) = referer.filter(|s| site_url(s)) {
                        request = request.header(header::REFERER, ref_url.as_str());
                    }
                    let accept = if is_image {
                        "image/avif,image/webp,image/apng,image/*,*/*;q=0.8"
                    } else {
                        "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
                    };
                    request = request.header(header::ACCEPT, accept);
                    if u.host_str() == Some(PRIVATE) {
                        if !session.is_logged_in() || !session.has_valid_igneous() {
                            return Err(
                                "里站需要已登录且有效的 igneous 通行证。请前往「账号与设置」登录或刷新里站通行证。"
                                    .into(),
                            );
                        }
                        request = request.header(header::COOKIE, session.cookie_header_for(true, true));
                    } else if site_url(u) {
                        request = request.header(header::COOKIE, session.cookie_header_for(false, false));
                    }
                    Ok(request)
                },
                |e| {
                    if e.is_timeout() {
                        "连接超时（节点响应慢，可重试或换源）。".to_string()
                    } else if e.is_connect() {
                        "无法连接站点或图床节点，请检查网络或代理设置。".to_string()
                    } else {
                        format!("网络请求失败：{e}")
                    }
                },
                "站点返回了无效的跳转地址。",
                "站点重定向次数过多。",
            );
        let mut response = receive_progress(headers, idle).await??;

        if response.status() == StatusCode::TOO_MANY_REQUESTS
            || response.status() == StatusCode::SERVICE_UNAVAILABLE
        {
            return Err(format!(
                "触发站点临时限流（HTTP {}），请稍候重试。",
                response.status().as_u16()
            ));
        }
        if response.status() == StatusCode::NOT_FOUND
            && crate::gallery::gallery_url(response.url().clone()).is_some()
        {
            let site = if response.url().host_str() == Some(PRIVATE) {
                "里站"
            } else {
                "表站"
            };
            return Err(format!("{site}未找到该画廊（404）。链接可能已失效，或当前账号无法查看。"));
        }
        if !response.status().is_success() {
            return Err(format!("站点返回 HTTP {}。", response.status().as_u16()));
        }

        if response.content_length().is_some_and(|n| n > limit as u64) {
            return Err("返回的文件超过大小限制。".into());
        }

        let mut bytes = Vec::with_capacity(
            response
                .content_length()
                .map(|n| n.min(6 * 1024 * 1024) as usize)
                .unwrap_or(16 * 1024),
        );
        while let Some(chunk) = receive_progress(response.chunk(), idle)
            .await?
            .map_err(|_| "下载数据时连接中断，请重试。".to_string())?
        {
            if bytes.len() + chunk.len() > limit {
                return Err("返回的文件超过大小限制。".into());
            }
            bytes.extend_from_slice(&chunk);
        }
        Ok(bytes)
    }
}

async fn receive_progress<T>(
    operation: impl Future<Output = T>,
    idle: Option<Duration>,
) -> Result<T, String> {
    match idle {
        Some(budget) => tokio::time::timeout(budget, operation)
            .await
            .map_err(|_| "图片传输停滞，请重试。".to_string()),
        None => Ok(operation.await),
    }
}

fn client_builder(proxy_url: &str) -> Result<reqwest::ClientBuilder, String> {
    let mut builder = Client::builder()
        .user_agent(USER_AGENT)
        .connect_timeout(Duration::from_secs(10))
        .pool_max_idle_per_host(24)
        .pool_idle_timeout(Duration::from_secs(90))
        .tcp_nodelay(true)
        .http2_adaptive_window(true)
        .http2_keep_alive_interval(Some(Duration::from_secs(20)))
        .http2_keep_alive_while_idle(true)
        .redirect(redirect::Policy::none());

    if !proxy_url.is_empty() {
        let proxy = Proxy::all(proxy_url)
            .map_err(|e| format!("代理地址无效 ({proxy_url})：{e}"))?;
        builder = builder.proxy(proxy);
    }

    Ok(builder)
}

fn build_client_for_proxy(proxy_url: &str) -> Result<Client, String> {
    client_builder(proxy_url)?
        .build()
        .map_err(|e| format!("初始化网络客户端失败：{e}"))
}

#[cfg(test)]
mod reader_tests {
    use super::*;

    #[tokio::test]
    async fn slow_progress_is_not_a_stall() {
        let budget = Duration::from_millis(120);
        let start = tokio::time::Instant::now();
        for _ in 0..5 {
            receive_progress(tokio::time::sleep(Duration::from_millis(35)), Some(budget))
                .await
                .unwrap();
        }
        assert!(start.elapsed() > budget);
        let result = receive_progress(std::future::pending::<()>(), Some(budget)).await;
        assert!(result.is_err());
    }
}
