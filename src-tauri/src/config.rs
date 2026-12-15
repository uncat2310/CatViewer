use serde::{Deserialize, Serialize};
use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
    sync::{
        RwLock,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
};

pub struct AtomicBusyGuard {
    flag: &'static AtomicBool,
}

impl AtomicBusyGuard {
    pub fn try_acquire(flag: &'static AtomicBool) -> Option<Self> {
        flag.compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .ok()
            .map(|_| Self { flag })
    }
}

impl Drop for AtomicBusyGuard {
    fn drop(&mut self) {
        self.flag.store(false, Ordering::Release);
    }
}

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct SessionData {
    pub ipb_member_id: String,
    pub ipb_pass_hash: String,
    pub igneous: String,
    pub sk: String,
    /// "unlocked" | "mystery" | "none" | "error"
    pub ex_status: String,
    pub ex_message: String,
}

impl SessionData {
    pub fn is_logged_in(&self) -> bool {
        !self.ipb_member_id.is_empty() && !self.ipb_pass_hash.is_empty()
    }

    pub fn has_valid_igneous(&self) -> bool {
        !self.igneous.is_empty() && !self.igneous.eq_ignore_ascii_case("mystery")
    }

    pub fn cookie_header_for(&self, is_ex: bool, include_igneous: bool) -> String {
        let mut parts = Vec::new();
        if !self.ipb_member_id.is_empty() && !self.ipb_pass_hash.is_empty() {
            parts.push(format!("ipb_member_id={}", self.ipb_member_id));
            parts.push(format!("ipb_pass_hash={}", self.ipb_pass_hash));
        }
        if is_ex && include_igneous && self.has_valid_igneous() {
            parts.push(format!("igneous={}", self.igneous));
        }
        if !self.sk.is_empty() {
            parts.push(format!("sk={}", self.sk));
        }
        // Always bypass content warnings on gallery pages
        parts.push("nw=1".to_string());
        parts.join("; ")
    }

    pub fn public_summary(&self) -> SessionSummary {
        SessionSummary {
            logged_in: self.is_logged_in(),
            member_id: self.ipb_member_id.clone(),
            has_pass_hash: !self.ipb_pass_hash.is_empty(),
            has_igneous: self.has_valid_igneous(),
            igneous_preview: if self.igneous.is_empty() {
                String::new()
            } else if self.igneous.eq_ignore_ascii_case("mystery") {
                "mystery".to_string()
            } else if self.igneous.chars().count() > 6 {
                let prefix: String = self.igneous.chars().take(4).collect();
                format!("{prefix}***")
            } else {
                "***".to_string()
            },
            ex_status: if self.ex_status.is_empty() {
                if self.has_valid_igneous() {
                    "unlocked".to_string()
                } else {
                    "none".to_string()
                }
            } else {
                self.ex_status.clone()
            },
            ex_message: self.ex_message.clone(),
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct SessionSummary {
    pub logged_in: bool,
    pub member_id: String,
    pub has_pass_hash: bool,
    pub has_igneous: bool,
    pub igneous_preview: String,
    pub ex_status: String,
    pub ex_message: String,
}

fn default_true() -> bool {
    true
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct AppSettings {
    /// "public" | "private"
    pub site: String,
    /// Empty means use Windows system proxy / direct. Examples: "http://127.0.0.1:7890", "socks5://127.0.0.1:7890"
    pub proxy_url: String,
    /// Number of upcoming pages to prefetch concurrently
    pub preload_count: usize,
    /// Max concurrent image downloads
    pub concurrency: usize,
    /// "single" | "double-rtl" | "double-ltr" | "webtoon"
    pub reader_mode: String,
    /// "contain" | "width" | "original"
    pub fit_mode: String,
    pub page_turn: String,
    /// "dark" | "light" | "system"
    pub theme: String,
    /// Disk cache size cap in MB
    pub cache_limit_mb: u64,
    /// In-memory LRU cache ceiling in MB (64..=256)
    pub mem_cache_mb: usize,
    /// Catalog & detail metadata cache TTL in minutes (1..=120)
    pub meta_cache_minutes: u64,
    /// Automatically check GitHub releases on startup
    pub auto_check_updates: bool,
    /// "standard" | "prefer_original" | "strict_original"
    pub image_quality: String,
    /// Seamless continuous scroll (true) vs classic paged navigation (false)
    #[serde(default = "default_true")]
    pub continuous_scroll: bool,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            site: "public".to_string(),
            proxy_url: String::new(),
            preload_count: 8,
            concurrency: 6,
            reader_mode: "single".to_string(),
            fit_mode: "contain".to_string(),
            page_turn: "slide".to_string(),
            theme: "system".to_string(),
            cache_limit_mb: 1024,
            mem_cache_mb: 96,
            meta_cache_minutes: 15,
            auto_check_updates: true,
            image_quality: "standard".to_string(),
            continuous_scroll: true,
        }
    }
}

pub struct ConfigStore {
    session_path: PathBuf,
    settings_path: PathBuf,
    session: RwLock<SessionData>,
    settings: RwLock<AppSettings>,
}

impl ConfigStore {
    pub fn open(data_dir: &Path) -> Result<Self, String> {
        fs::create_dir_all(data_dir).map_err(|e| format!("无法创建数据目录：{e}"))?;
        let session_path = data_dir.join("session.json");
        let settings_path = data_dir.join("settings.json");

        let session = match fs::read(&session_path) {
            Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or_default(),
            Err(_) => SessionData::default(),
        };
        let settings = match fs::read(&settings_path) {
            Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or_default(),
            Err(_) => AppSettings::default(),
        };

        Ok(Self {
            session_path,
            settings_path,
            session: RwLock::new(session),
            settings: RwLock::new(settings),
        })
    }

    pub fn get_session(&self) -> SessionData {
        self.session.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn save_session(&self, data: SessionData) -> Result<(), String> {
        atomic_write_json(&self.session_path, &data)?;
        if let Ok(mut guard) = self.session.write() {
            *guard = data;
        }
        Ok(())
    }

    pub fn clear_session(&self) -> Result<(), String> {
        self.save_session(SessionData::default())
    }

    pub fn get_settings(&self) -> AppSettings {
        self.settings.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn save_settings(&self, mut data: AppSettings) -> Result<AppSettings, String> {
        data.preload_count = data.preload_count.clamp(0, 15);
        data.concurrency = data.concurrency.clamp(1, 10);
        data.cache_limit_mb = data.cache_limit_mb.clamp(64, 8192);
        data.mem_cache_mb = data.mem_cache_mb.clamp(48, 256);
        data.meta_cache_minutes = data.meta_cache_minutes.clamp(1, 120);
        data.proxy_url = data.proxy_url.trim().to_string();
        if !matches!(data.site.as_str(), "public" | "private") {
            data.site = "public".to_string();
        }
        if !matches!(
            data.reader_mode.as_str(),
            "single" | "double-rtl" | "double-ltr" | "webtoon"
        ) {
            data.reader_mode = "single".to_string();
        }
        if !matches!(data.fit_mode.as_str(), "contain" | "width" | "original") {
            data.fit_mode = "contain".to_string();
        }
        if !matches!(data.page_turn.as_str(), "slide" | "cover" | "curl" | "none") {
            data.page_turn = "slide".to_string();
        }
        if !matches!(data.theme.as_str(), "dark" | "light" | "system") {
            data.theme = "system".to_string();
        }
        if !matches!(
            data.image_quality.as_str(),
            "standard" | "prefer_original" | "strict_original"
        ) {
            data.image_quality = "standard".to_string();
        }
        atomic_write_json(&self.settings_path, &data)?;
        if let Ok(mut guard) = self.settings.write() {
            *guard = data.clone();
        }
        Ok(data)
    }
}

pub fn atomic_write_json<T: Serialize>(path: &Path, value: &T) -> Result<(), String> {
    let bytes = serde_json::to_vec_pretty(value).map_err(|e| format!("序列化失败：{e}"))?;
    atomic_write_json_bytes(path, &bytes)
}

pub fn atomic_write_json_bytes(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let dir = path.parent().ok_or("无效的配置路径")?;
    fs::create_dir_all(dir).map_err(|e| format!("无法创建目录：{e}"))?;
    let mut temp =
        tempfile::NamedTempFile::new_in(dir).map_err(|e| format!("无法创建临时文件：{e}"))?;
    temp.write_all(bytes)
        .map_err(|e| format!("写入失败：{e}"))?;
    temp.persist(path)
        .map_err(|e| format!("保存文件失败：{e}"))?;
    Ok(())
}

static TMP_FILE_SEQ: AtomicU64 = AtomicU64::new(0);

/// Atomically writes raw bytes to `path` via a sibling temporary file (`{name}.tmp.{pid}.{seq}`)
/// and `fs::rename`, preventing partially written or 0-byte files on crash or concurrent reads.
pub fn atomic_write_bytes(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let file_name = path.file_name().and_then(|n| n.to_str()).unwrap_or("file");
    let seq = TMP_FILE_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_path = path.with_file_name(format!("{file_name}.tmp.{}.{seq}", std::process::id()));
    if let Err(e) = fs::write(&tmp_path, bytes) {
        let _ = fs::remove_file(&tmp_path);
        return Err(e);
    }
    if let Err(e) = fs::rename(&tmp_path, path) {
        let _ = fs::remove_file(&tmp_path);
        return Err(e);
    }
    Ok(())
}

#[test]
fn reader_effect_is_backward_compatible() {
    let settings: AppSettings =
        serde_json::from_str(r#"{"reader_mode":"double-rtl","theme":"light"}"#).unwrap();
    assert_eq!(settings.page_turn, "slide");
    assert_eq!(settings.reader_mode, "double-rtl");
    assert_eq!(settings.theme, "light");
    let dir = tempfile::tempdir().unwrap();
    let store = ConfigStore::open(dir.path()).unwrap();
    let saved = store
        .save_settings(AppSettings {
            page_turn: "curl".into(),
            ..settings
        })
        .unwrap();
    assert_eq!(
        ConfigStore::open(dir.path())
            .unwrap()
            .get_settings()
            .page_turn,
        "curl"
    );
    assert_eq!(
        store
            .save_settings(AppSettings {
                page_turn: "unknown".into(),
                ..saved
            })
            .unwrap()
            .page_turn,
        "slide"
    );
}
