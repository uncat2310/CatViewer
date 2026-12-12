use crate::{
    config::{ConfigStore, atomic_write_bytes},
    gallery::{
        Catalog, Detail, PRIVATE, detect_image_mime, gallery_url, make_page_url,
        parse_gallery_id_token, parse_image_page, parse_previews, parse_showpage_api,
    },
    net::Network,
};
use scraper::Html;
use serde::Serialize;
use std::{
    collections::{HashMap, HashSet, VecDeque},
    fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, RwLock, mpsc},
    time::{Duration, Instant},
};
use tokio::sync::{Mutex as AsyncMutex, OnceCell, Semaphore};
use url::Url;

const MAX_RUNTIMES: usize = 32;
const MAX_META_ENTRIES: usize = 64;

#[derive(Clone)]
pub struct CachedImage {
    pub bytes: Arc<Vec<u8>>,
    pub mime: String,
}

struct MemoryLru {
    max_bytes: usize,
    map: HashMap<String, CachedImage>,
    order: VecDeque<String>,
    total_bytes: usize,
}

impl MemoryLru {
    fn new(max_bytes: usize) -> Self {
        Self {
            max_bytes,
            map: HashMap::new(),
            order: VecDeque::new(),
            total_bytes: 0,
        }
    }

    fn get(&mut self, key: &str) -> Option<CachedImage> {
        let item = self.map.get(key)?.clone();
        if let Some(pos) = self.order.iter().position(|k| k == key) {
            self.order.remove(pos);
        }
        self.order.push_back(key.to_string());
        Some(item)
    }

    fn insert(&mut self, key: String, item: CachedImage) {
        let size = item.bytes.len();
        if size > self.max_bytes / 2 {
            return;
        }
        if let Some(old) = self.map.remove(&key) {
            self.total_bytes = self.total_bytes.saturating_sub(old.bytes.len());
            if let Some(pos) = self.order.iter().position(|k| k == &key) {
                self.order.remove(pos);
            }
        }
        while self.total_bytes + size > self.max_bytes {
            let Some(evict_key) = self.order.pop_front() else {
                break;
            };
            if let Some(removed) = self.map.remove(&evict_key) {
                self.total_bytes = self.total_bytes.saturating_sub(removed.bytes.len());
            }
        }
        self.total_bytes += size;
        self.order.push_back(key.clone());
        self.map.insert(key, item);
    }

    fn remove(&mut self, key: &str) {
        if let Some(old) = self.map.remove(key) {
            self.total_bytes = self.total_bytes.saturating_sub(old.bytes.len());
            if let Some(pos) = self.order.iter().position(|k| k == key) {
                self.order.remove(pos);
            }
        }
    }

    fn clear(&mut self) {
        self.map.clear();
        self.order.clear();
        self.total_bytes = 0;
    }

    fn set_limit(&mut self, max_bytes: usize) {
        self.max_bytes = max_bytes.max(4 * 1024 * 1024);
        while self.total_bytes > self.max_bytes {
            let Some(evict_key) = self.order.pop_front() else {
                break;
            };
            if let Some(removed) = self.map.remove(&evict_key) {
                self.total_bytes = self.total_bytes.saturating_sub(removed.bytes.len());
            }
        }
    }
}

struct TtlMap<T> {
    map: HashMap<String, (Instant, T)>,
    order: VecDeque<String>,
}

impl<T: Clone> Default for TtlMap<T> {
    fn default() -> Self {
        Self {
            map: HashMap::new(),
            order: VecDeque::new(),
        }
    }
}

impl<T: Clone> TtlMap<T> {
    fn get(&mut self, key: &str, ttl: Duration) -> Option<T> {
        let now = Instant::now();
        if let Some((ts, val)) = self.map.get(key)
            && now.duration_since(*ts) <= ttl {
                return Some(val.clone());
            }
        if self.map.remove(key).is_some() {
            self.order.retain(|k| k != key);
        }
        None
    }

    fn insert(&mut self, key: String, val: T) {
        if self.map.contains_key(&key)
            && let Some(pos) = self.order.iter().position(|k| k == &key) {
                self.order.remove(pos);
            }
        while self.order.len() >= MAX_META_ENTRIES {
            if let Some(old) = self.order.pop_front() {
                self.map.remove(&old);
            }
        }
        self.order.push_back(key.clone());
        self.map.insert(key, (Instant::now(), val));
    }

    fn clear(&mut self) {
        self.map.clear();
        self.order.clear();
    }
}

struct GalleryRuntime {
    page_size: usize,
    total: usize,
    showkey: Option<String>,
    ptokens: HashMap<usize, String>,
    skip_hath_keys: HashMap<usize, String>,
    showkey_gate: Arc<AsyncMutex<()>>,
}

impl Default for GalleryRuntime {
    fn default() -> Self {
        Self {
            page_size: 0,
            total: 0,
            showkey: None,
            ptokens: HashMap::new(),
            skip_hath_keys: HashMap::new(),
            showkey_gate: Arc::new(AsyncMutex::new(())),
        }
    }
}

/// RAII guard that removes a singleflight entry on completion OR task cancellation,
/// and only if the map still points to the exact same `Arc` cell (safe under `force_reload`).
pub struct InflightGuard<'a, K: Eq + std::hash::Hash, V> {
    map: &'a Mutex<HashMap<K, Arc<V>>>,
    key: Option<K>,
    cell: Arc<V>,
}

impl<'a, K: Eq + std::hash::Hash, V> InflightGuard<'a, K, V> {
    fn new(map: &'a Mutex<HashMap<K, Arc<V>>>, key: K, cell: Arc<V>) -> Self {
        Self {
            map,
            key: Some(key),
            cell,
        }
    }
}

impl<K: Eq + std::hash::Hash, V> Drop for InflightGuard<'_, K, V> {
    fn drop(&mut self) {
        if let Some(key) = self.key.take()
            && let Ok(mut guard) = self.map.lock()
            && guard.get(&key).is_some_and(|c| Arc::ptr_eq(c, &self.cell))
        {
            guard.remove(&key);
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct CacheStats {
    pub disk_bytes: u64,
    pub disk_files: usize,
    pub memory_bytes: usize,
    pub memory_items: usize,
}

type InflightCell = Arc<OnceCell<Result<CachedImage, String>>>;
type OverviewCell = Arc<OnceCell<Result<(), String>>>;
type DetailCell = Arc<OnceCell<Result<Detail, String>>>;

pub struct ImageCacheEngine {
    network: Arc<Network>,
    config: Arc<ConfigStore>,
    cache_pages_dir: PathBuf,
    cache_thumbs_dir: PathBuf,
    cache_meta_dir: PathBuf,
    downloads_dir: PathBuf,
    thumb_mem: Mutex<MemoryLru>,
    page_mem: Mutex<MemoryLru>,
    catalog_cache: Mutex<TtlMap<Catalog>>,
    detail_cache: Mutex<TtlMap<Detail>>,
    runtimes: RwLock<HashMap<u64, Arc<tokio::sync::RwLock<GalleryRuntime>>>>,
    runtime_order: Mutex<VecDeque<u64>>,
    inflight_pages: Mutex<HashMap<(u64, usize), InflightCell>>,
    inflight_thumbs: Mutex<HashMap<String, InflightCell>>,
    inflight_overviews: Mutex<HashMap<(u64, usize), OverviewCell>>,
    inflight_details: Mutex<HashMap<String, DetailCell>>,
    disk_writer: mpsc::SyncSender<(PathBuf, Arc<Vec<u8>>, bool)>,
    /// Dedicated high-concurrency pool for homepage covers & detail preview sprites over HTTP/2
    thumb_slots: Arc<Semaphore>,
    /// Dedicated pool for active user-facing full-resolution reader pages
    active_slots: Arc<Semaphore>,
    /// Separate pool for background prefetching so it never starves active reads (hot-swappable on settings change)
    prefetch_slots: RwLock<Arc<Semaphore>>,
}

impl ImageCacheEngine {
    pub fn new(
        data_dir: &Path,
        network: Arc<Network>,
        config: Arc<ConfigStore>,
    ) -> Result<Self, String> {
        let cache_pages_dir = data_dir.join("cache").join("pages");
        let cache_thumbs_dir = data_dir.join("cache").join("thumbs");
        let cache_meta_dir = data_dir.join("cache").join("meta");
        let downloads_dir = data_dir.join("downloads");
        fs::create_dir_all(&cache_pages_dir).map_err(|e| format!("创建页面缓存目录失败：{e}"))?;
        fs::create_dir_all(&cache_thumbs_dir)
            .map_err(|e| format!("创建缩略图缓存目录失败：{e}"))?;
        fs::create_dir_all(&cache_meta_dir).map_err(|e| format!("创建元数据缓存目录失败：{e}"))?;
        fs::create_dir_all(&downloads_dir).map_err(|e| format!("创建下载目录失败：{e}"))?;

        // Single dedicated background disk-writer thread:
        // keeps hot image & metadata responses 0ms disk-wait while coalescing atomic writes safely.
        let (tx, rx) = mpsc::sync_channel::<(PathBuf, Arc<Vec<u8>>, bool)>(192);
        std::thread::Builder::new()
            .name("eh-disk-cache".into())
            .spawn(move || {
                while let Ok((path, bytes, overwrite)) = rx.recv() {
                    if !overwrite && fs::metadata(&path).is_ok_and(|m| m.len() > 0) {
                        continue;
                    }
                    let _ = atomic_write_bytes(&path, &bytes);
                }
            })
            .map_err(|e| format!("启动后台缓存写入线程失败：{e}"))?;

        let settings = config.get_settings();
        let conc = settings.concurrency.clamp(1, 10);
        let total_mem = settings.mem_cache_mb.clamp(48, 256) * 1024 * 1024;
        let thumb_mem_cap = (total_mem * 3) / 10;
        let page_mem_cap = total_mem - thumb_mem_cap;
        Ok(Self {
            network,
            config,
            cache_pages_dir,
            cache_thumbs_dir,
            cache_meta_dir,
            downloads_dir,
            thumb_mem: Mutex::new(MemoryLru::new(thumb_mem_cap)),
            page_mem: Mutex::new(MemoryLru::new(page_mem_cap)),
            catalog_cache: Mutex::new(TtlMap::default()),
            detail_cache: Mutex::new(TtlMap::default()),
            runtimes: RwLock::new(HashMap::new()),
            runtime_order: Mutex::new(VecDeque::new()),
            inflight_pages: Mutex::new(HashMap::new()),
            inflight_thumbs: Mutex::new(HashMap::new()),
            inflight_overviews: Mutex::new(HashMap::new()),
            inflight_details: Mutex::new(HashMap::new()),
            disk_writer: tx,
            thumb_slots: Arc::new(Semaphore::new(18)),
            active_slots: Arc::new(Semaphore::new(8)),
            prefetch_slots: RwLock::new(Arc::new(Semaphore::new(conc))),
        })
    }

    pub fn apply_concurrency(&self, concurrency: usize) {
        let conc = concurrency.clamp(1, 10);
        if let Ok(mut guard) = self.prefetch_slots.write() {
            *guard = Arc::new(Semaphore::new(conc));
        }
    }

    pub fn apply_memory_limit(&self, mem_cache_mb: usize) {
        let total_mem = mem_cache_mb.clamp(48, 256) * 1024 * 1024;
        let thumb_cap = (total_mem * 3) / 10;
        let page_cap = total_mem - thumb_cap;
        if let Ok(mut m) = self.thumb_mem.lock() {
            m.set_limit(thumb_cap);
        }
        if let Ok(mut m) = self.page_mem.lock() {
            m.set_limit(page_cap);
        }
    }

    fn meta_ttl(&self) -> Duration {
        Duration::from_secs(self.config.get_settings().meta_cache_minutes.clamp(1, 120) * 60)
    }

    fn meta_disk_path(&self, prefix: &str, key: &str) -> PathBuf {
        self.cache_meta_dir
            .join(format!("{prefix}_{:016x}.json", fnv1a64(key.as_bytes())))
    }

    fn read_disk_meta<T: serde::de::DeserializeOwned>(&self, path: &Path, ttl: Duration) -> Option<T> {
        let meta = fs::metadata(path).ok()?;
        let modified = meta.modified().ok()?;
        let age = std::time::SystemTime::now().duration_since(modified).ok()?;
        if age > ttl {
            return None;
        }
        let bytes = fs::read(path).ok()?;
        serde_json::from_slice(&bytes).ok()
    }

    pub fn get_cached_catalog(&self, key: &str) -> Option<Catalog> {
        let ttl = self.meta_ttl();
        if let Some(hit) = self.catalog_cache.lock().ok()?.get(key, ttl) {
            return Some(hit);
        }
        let path = self.meta_disk_path("c", key);
        let disk_hit: Catalog = self.read_disk_meta(&path, ttl)?;
        if let Ok(mut c) = self.catalog_cache.lock() {
            c.insert(key.to_string(), disk_hit.clone());
        }
        Some(disk_hit)
    }

    pub fn put_cached_catalog(&self, key: String, cat: Catalog) {
        if let Ok(bytes) = serde_json::to_vec(&cat) {
            let path = self.meta_disk_path("c", &key);
            let _ = self.disk_writer.try_send((path, Arc::new(bytes), true));
        }
        if let Ok(mut c) = self.catalog_cache.lock() {
            c.insert(key, cat);
        }
    }

    pub fn get_cached_detail(&self, key: &str) -> Option<Detail> {
        let ttl = self.meta_ttl();
        if let Some(hit) = self.detail_cache.lock().ok()?.get(key, ttl) {
            return Some(hit);
        }
        let path = self.meta_disk_path("d", key);
        let disk_hit: Detail = self.read_disk_meta(&path, ttl)?;
        if let Ok(mut c) = self.detail_cache.lock() {
            c.insert(key.to_string(), disk_hit.clone());
        }
        Some(disk_hit)
    }

    pub fn put_cached_detail(&self, key: String, detail: Detail) {
        if let Ok(bytes) = serde_json::to_vec(&detail) {
            let path = self.meta_disk_path("d", &key);
            let _ = self.disk_writer.try_send((path, Arc::new(bytes), true));
        }
        if let Ok(mut c) = self.detail_cache.lock() {
            c.insert(key, detail);
        }
    }

    pub fn acquire_detail_cell(
        &self,
        key: &str,
    ) -> (DetailCell, InflightGuard<'_, String, OnceCell<Result<Detail, String>>>) {
        let mut guard = self.inflight_details.lock().expect("inflight_details lock");
        let cell = guard
            .entry(key.to_string())
            .or_insert_with(|| Arc::new(OnceCell::new()))
            .clone();
        drop(guard);
        let cleanup = InflightGuard::new(&self.inflight_details, key.to_string(), cell.clone());
        (cell, cleanup)
    }

    pub fn clear_metadata_caches(&self) {
        if let Ok(mut c) = self.catalog_cache.lock() {
            c.clear();
        }
        if let Ok(mut c) = self.detail_cache.lock() {
            c.clear();
        }
        if self.cache_meta_dir.exists() {
            let _ = fs::remove_dir_all(&self.cache_meta_dir);
            let _ = fs::create_dir_all(&self.cache_meta_dir);
        }
    }

    /// Selectively invalidates favorites.php catalog entries and a specific gallery's detail cache
    /// so cloud favorite edits reflect immediately without flushing unrelated feed caches.
    pub fn invalidate_cloud_favorite_caches(&self, gallery_url: &str) {
        if let Ok(mut c) = self.catalog_cache.lock() {
            let fav_keys: Vec<String> = c
                .map
                .keys()
                .filter(|k| k.contains("favorites.php"))
                .cloned()
                .collect();
            for k in &fav_keys {
                c.map.remove(k);
                let _ = fs::remove_file(self.meta_disk_path("c", k));
            }
            c.order.retain(|k| !k.contains("favorites.php"));
        }
        // Also clear default favorites.php disk files in case they were only on disk
        for base in [
            "https://e-hentai.org/favorites.php",
            "https://exhentai.org/favorites.php",
        ] {
            let _ = fs::remove_file(self.meta_disk_path("c", base));
            for slot in 0u8..=9 {
                let _ = fs::remove_file(self.meta_disk_path("c", &format!("{base}?favcat={slot}")));
            }
        }
        if let Ok(mut d) = self.detail_cache.lock() {
            let detail_keys: Vec<String> = d
                .map
                .keys()
                .filter(|k| k.starts_with(gallery_url))
                .cloned()
                .collect();
            for k in &detail_keys {
                d.map.remove(k);
                let _ = fs::remove_file(self.meta_disk_path("d", k));
            }
            d.order.retain(|k| !k.starts_with(gallery_url));
        }
        let _ = fs::remove_file(self.meta_disk_path("d", gallery_url));
    }

    /// Registers parsed gallery detail previews & metadata into the runtime cache
    pub async fn seed_detail(&self, detail: &Detail) {
        let rt = self.get_or_create_runtime(detail.gallery.gid);
        let mut guard = rt.write().await;
        if detail.total > 0 {
            guard.total = detail.total;
        }
        if detail.page_size > 0 && detail.current_overview_page == 0 {
            guard.page_size = detail.page_size;
        }
        for (&page, item) in &detail.previews {
            guard.ptokens.insert(page, item.ptoken.clone());
        }
    }

    fn get_or_create_runtime(&self, gid: u64) -> Arc<tokio::sync::RwLock<GalleryRuntime>> {
        if let Ok(read) = self.runtimes.read()
            && let Some(existing) = read.get(&gid) {
                return existing.clone();
            }
        let mut write = self.runtimes.write().expect("runtimes rwlock");
        if let Some(existing) = write.get(&gid) {
            return existing.clone();
        }
        if let Ok(mut order) = self.runtime_order.lock() {
            while order.len() >= MAX_RUNTIMES {
                if let Some(old_gid) = order.pop_front() {
                    write.remove(&old_gid);
                }
            }
            order.push_back(gid);
        }
        let rt = Arc::new(tokio::sync::RwLock::new(GalleryRuntime::default()));
        write.insert(gid, rt.clone());
        rt
    }

    fn mem_page_key(gid: u64, page: usize, orig: bool) -> String {
        if orig {
            format!("p:{gid}:{page}:o")
        } else {
            format!("p:{gid}:{page}")
        }
    }

    fn mem_thumb_key(url: &str) -> String {
        format!("t:{:016x}", fnv1a64(url.as_bytes()))
    }

    fn disk_page_path(&self, gid: u64, page: usize, orig: bool) -> PathBuf {
        let filename = if orig {
            format!("{page}_orig.bin")
        } else {
            format!("{page}.bin")
        };
        self.cache_pages_dir.join(gid.to_string()).join(filename)
    }

    pub fn download_page_path(&self, gid: u64, page: usize) -> PathBuf {
        self.downloads_dir
            .join(gid.to_string())
            .join(format!("{page}.bin"))
    }

    pub fn wants_original(&self) -> bool {
        matches!(
            self.config.get_settings().image_quality.as_str(),
            "prefer_original" | "strict_original"
        )
    }

    pub fn download_concurrency(&self) -> usize {
        let s = self.config.get_settings();
        if matches!(s.image_quality.as_str(), "prefer_original" | "strict_original") {
            // Gentle concurrency in original mode avoids triggering E-Hentai fullimg burst limits
            s.concurrency.clamp(1, 3)
        } else {
            s.concurrency.clamp(4, 8)
        }
    }

    fn disk_thumb_path(&self, url: &str) -> PathBuf {
        let h = format!("{:016x}", fnv1a64(url.as_bytes()));
        self.cache_thumbs_dir.join(format!("{h}.bin"))
    }

    async fn read_disk_image_async(bin_path: PathBuf) -> Option<CachedImage> {
        tokio::task::spawn_blocking(move || {
            let bytes = fs::read(&bin_path).ok()?;
            if bytes.is_empty() {
                return None;
            }
            let mime = detect_image_mime(&bytes).unwrap_or("image/jpeg").to_string();
            Some(CachedImage {
                bytes: Arc::new(bytes),
                mime,
            })
        })
        .await
        .ok()
        .flatten()
    }

    fn enqueue_disk_write(&self, bin_path: PathBuf, bytes: Arc<Vec<u8>>) {
        let _ = self.disk_writer.try_send((bin_path, bytes, false));
    }

    pub fn is_page_cached(&self, gid: u64, page: usize) -> bool {
        let orig = self.wants_original();
        let key_orig = Self::mem_page_key(gid, page, true);
        let key_std = Self::mem_page_key(gid, page, false);
        if self
            .page_mem
            .lock()
            .map(|m| m.map.contains_key(&key_orig) || (!orig && m.map.contains_key(&key_std)))
            .unwrap_or(false)
        {
            return true;
        }
        if fs::metadata(self.download_page_path(gid, page)).is_ok_and(|m| m.len() > 0) {
            return true;
        }
        fs::metadata(self.disk_page_path(gid, page, true)).is_ok_and(|m| m.len() > 0)
            || (!orig
                && fs::metadata(self.disk_page_path(gid, page, false)).is_ok_and(|m| m.len() > 0))
    }

    pub fn cached_pages_list(&self, gid: u64, total: usize) -> Vec<usize> {
        let cap = total.min(5000);
        let mut found = HashSet::new();

        // 1. Check RAM pages (O(N_mem), zero syscalls)
        let prefix = format!("p:{gid}:");
        if let Ok(mem) = self.page_mem.lock() {
            for k in mem.map.keys() {
                if let Some(rest) = k.strip_prefix(&prefix)
                    && let Some(num_part) = rest.split(':').next()
                    && let Ok(p) = num_part.parse::<usize>()
                    && p >= 1
                    && p <= cap
                {
                    found.insert(p);
                }
            }
        }

        // 2. Single directory listing for downloads & page cache instead of 2*total stat() calls
        for dir in [
            self.downloads_dir.join(gid.to_string()),
            self.cache_pages_dir.join(gid.to_string()),
        ] {
            if let Ok(entries) = fs::read_dir(dir) {
                for entry in entries.flatten() {
                    if let Some(name) = entry.file_name().to_str()
                        && let Some(stem) = name.strip_suffix(".bin")
                        && let Ok(p) = stem.strip_suffix("_orig").unwrap_or(stem).parse::<usize>()
                        && p >= 1
                        && p <= cap
                    {
                        found.insert(p);
                    }
                }
            }
        }

        let mut out: Vec<usize> = found.into_iter().collect();
        out.sort_unstable();
        out
    }

    /// Concurrently pre-warms a batch of cover or detail preview thumbnails in Rust over HTTP/2
    /// so they are already in RAM before WebView2's 6-connection localhost queue requests them.
    pub fn prewarm_thumbs(self: &Arc<Self>, urls: Vec<String>, referer: Option<String>) {
        let mut seen = HashSet::new();
        for url in urls {
            if url.is_empty() || !seen.insert(url.clone()) {
                continue;
            }
            let mkey = Self::mem_thumb_key(&url);
            if self
                .thumb_mem
                .lock()
                .map(|m| m.map.contains_key(&mkey))
                .unwrap_or(false)
            {
                continue;
            }
            let engine = self.clone();
            let ref_copy = referer.clone();
            tauri::async_runtime::spawn(async move {
                let _ = engine.get_thumbnail(&url, ref_copy.as_deref()).await;
            });
        }
    }

    /// Fetch thumbnail with RAM LRU + async disk cache + singleflight dedup
    pub async fn get_thumbnail(
        self: &Arc<Self>,
        thumb_url: &str,
        referer_url: Option<&str>,
    ) -> Result<CachedImage, String> {
        let parsed = Url::parse(thumb_url).map_err(|_| "无效的缩略图地址")?;
        let mkey = Self::mem_thumb_key(thumb_url);

        if let Ok(mut mem) = self.thumb_mem.lock()
            && let Some(hit) = mem.get(&mkey) {
                return Ok(hit);
            }

        let bin_path = self.disk_thumb_path(thumb_url);
        if let Some(hit) = Self::read_disk_image_async(bin_path.clone()).await {
            if let Ok(mut mem) = self.thumb_mem.lock() {
                mem.insert(mkey, hit.clone());
            }
            return Ok(hit);
        }

        let cell = {
            let mut inflight = self.inflight_thumbs.lock().map_err(|_| "缩略图锁异常")?;
            inflight
                .entry(thumb_url.to_string())
                .or_insert_with(|| Arc::new(OnceCell::new()))
                .clone()
        };
        let _inflight_guard =
            InflightGuard::new(&self.inflight_thumbs, thumb_url.to_string(), cell.clone());

        let ref_parsed = referer_url.and_then(|s| Url::parse(s).ok());
        let engine = self.clone();
        let url_owned = thumb_url.to_string();

        cell.get_or_init(|| async move {
            let _permit = engine
                .thumb_slots
                .acquire()
                .await
                .map_err(|_| "缩略图服务暂不可用")?;
            let (bytes, mime) = engine.network.picture(parsed, ref_parsed.as_ref()).await?;
            let cached = CachedImage {
                bytes: Arc::new(bytes),
                mime: mime.to_string(),
            };
            if let Ok(mut mem) = engine.thumb_mem.lock() {
                mem.insert(Self::mem_thumb_key(&url_owned), cached.clone());
            }
            engine.enqueue_disk_write(bin_path, cached.bytes.clone());
            Ok(cached)
        })
        .await
        .clone()
    }

    /// Fetch a full gallery page image with:
    /// 1. Offline download check
    /// 2. Memory LRU check
    /// 3. Disk cache check
    /// 4. Singleflight deduplication
    /// 5. showpage API fast path + HTML fallback + H@H nl node failover
    pub async fn get_page(
        self: &Arc<Self>,
        gallery_url_str: &str,
        page: usize,
        force_reload: bool,
        is_prefetch: bool,
    ) -> Result<CachedImage, String> {
        let base = Url::parse(gallery_url_str)
            .ok()
            .and_then(gallery_url)
            .ok_or("无效的画廊地址")?;
        let (gid, _) = parse_gallery_id_token(&base).ok_or("无效的画廊 ID")?;
        if page == 0 || page > 100_000 {
            return Err("无效的页码".into());
        }

        let quality = self.config.get_settings().image_quality;
        let want_orig = matches!(quality.as_str(), "prefer_original" | "strict_original");
        let mkey = Self::mem_page_key(gid, page, want_orig);
        let mkey_orig = Self::mem_page_key(gid, page, true);

        if !force_reload {
            // 1. Check hot memory LRU cache first (0.05ms, zero disk syscall!)
            if let Ok(mut mem) = self.page_mem.lock() {
                if let Some(hit) = mem.get(&mkey_orig) {
                    return Ok(hit);
                }
                if !want_orig
                    && let Some(hit) = mem.get(&mkey)
                {
                    return Ok(hit);
                }
            }

            // 2. Check permanent offline downloads (offloaded from async thread)
            let dl_bin = self.download_page_path(gid, page);
            if let Some(hit) = Self::read_disk_image_async(dl_bin).await {
                if let Ok(mut mem) = self.page_mem.lock() {
                    mem.insert(mkey, hit.clone());
                }
                return Ok(hit);
            }

            // 3. Check disk cache (always prefer cached original if present)
            let orig_path = self.disk_page_path(gid, page, true);
            if let Some(hit) = Self::read_disk_image_async(orig_path).await {
                if let Ok(mut mem) = self.page_mem.lock() {
                    mem.insert(mkey_orig, hit.clone());
                }
                return Ok(hit);
            }
            if !want_orig {
                let bin_path = self.disk_page_path(gid, page, false);
                if let Some(hit) = Self::read_disk_image_async(bin_path).await {
                    if let Ok(mut mem) = self.page_mem.lock() {
                        mem.insert(mkey, hit.clone());
                    }
                    return Ok(hit);
                }
            }
        } else {
            // Force reload (user clicked "换源重载"): evict cached copies first
            if let Ok(mut mem) = self.page_mem.lock() {
                mem.remove(&mkey);
                mem.remove(&mkey_orig);
            }
            let _ = fs::remove_file(self.disk_page_path(gid, page, false));
            let _ = fs::remove_file(self.disk_page_path(gid, page, true));
        }

        // Singleflight deduplication
        let cell = {
            let mut inflight = self.inflight_pages.lock().map_err(|_| "页面下载锁异常")?;
            if force_reload {
                inflight.remove(&(gid, page));
            }
            inflight
                .entry((gid, page))
                .or_insert_with(|| Arc::new(OnceCell::new()))
                .clone()
        };
        let _inflight_guard = InflightGuard::new(&self.inflight_pages, (gid, page), cell.clone());

        let engine = self.clone();
        let base_clone = base.clone();

        cell.get_or_init(|| async move {
            let _permit = if is_prefetch {
                let sem = engine
                    .prefetch_slots
                    .read()
                    .map_err(|_| "下载队列锁异常")?
                    .clone();
                sem.acquire_owned().await
            } else {
                engine.active_slots.clone().acquire_owned().await
            }
            .map_err(|_| "下载队列已关闭")?;

            engine
                .fetch_page_from_network(&base_clone, gid, page, force_reload)
                .await
        })
        .await
        .clone()
    }

    async fn fetch_page_from_network(
        &self,
        base: &Url,
        gid: u64,
        page: usize,
        use_nl_immediately: bool,
    ) -> Result<CachedImage, String> {
        let ptoken = self.resolve_ptoken(base, gid, page).await?;
        let page_url = make_page_url(base, gid, page, &ptoken);
        let is_private = base.host_str() == Some(PRIVATE);

        let rt = self.get_or_create_runtime(gid);
        let gate = { rt.read().await.showkey_gate.clone() };

        // Serialize initial showkey acquisition once per gallery so concurrent prefetches
        // all reuse the fast showpage JSON API instead of bursting /s/ HTML pages!
        let mut cached_showkey = { rt.read().await.showkey.clone() };
        let mut info = None;

        if cached_showkey.is_none() && !use_nl_immediately {
            let _showkey_guard = gate.lock().await;
            cached_showkey = rt.read().await.showkey.clone();
            if cached_showkey.is_none() {
                let html = self.network.html(page_url.clone()).await?;
                let parsed = parse_image_page(&page_url, &html)?;
                {
                    let mut guard = rt.write().await;
                    if let Some(sk) = &parsed.showkey {
                        guard.showkey = Some(sk.clone());
                    }
                    if let Some(nl) = &parsed.skip_hath_key {
                        guard.skip_hath_keys.insert(page, nl.clone());
                    }
                }
                info = Some(parsed);
            }
        }

        let (cached_nl, prev_ptoken) = {
            let guard = rt.read().await;
            (
                guard.skip_hath_keys.get(&page).cloned(),
                if page > 1 {
                    guard.ptokens.get(&(page - 1)).cloned()
                } else {
                    None
                },
            )
        };

        // Step 1: Fast path via showpage JSON API whenever showkey is known
        if info.is_none() && !use_nl_immediately
            && let Some(sk) = cached_showkey {
                let prev_url = prev_ptoken.map(|pt| make_page_url(base, gid, page - 1, &pt));
                if let Ok(json_text) = self
                    .network
                    .showpage_api(is_private, gid, page, &ptoken, &sk, prev_url.as_ref())
                    .await
                    && let Ok(parsed) = parse_showpage_api(base, &json_text) {
                        info = Some(parsed);
                    }
            }

        // Step 2: HTML fallback (showkey expired or forced H@H nl reload)
        let info = match info {
            Some(v) => v,
            None => {
                let mut fetch_url = page_url.clone();
                if use_nl_immediately
                    && let Some(nl) = cached_nl.as_deref() {
                        fetch_url.query_pairs_mut().append_pair("nl", nl);
                    }
                let html = self.network.html(fetch_url).await?;
                let parsed = parse_image_page(&page_url, &html)?;
                {
                    let mut guard = rt.write().await;
                    if let Some(sk) = &parsed.showkey {
                        guard.showkey = Some(sk.clone());
                    }
                    if let Some(nl) = &parsed.skip_hath_key {
                        guard.skip_hath_keys.insert(page, nl.clone());
                    }
                }
                parsed
            }
        };

        if let Some(nl) = &info.skip_hath_key {
            let mut guard = rt.write().await;
            guard.skip_hath_keys.insert(page, nl.clone());
        }

        // Step 3: Download according to image_quality ("standard" | "prefer_original" | "strict_original")
        let quality = self.config.get_settings().image_quality;
        let want_orig = matches!(quality.as_str(), "prefer_original" | "strict_original");
        let strict_orig = quality == "strict_original";

        let mut downloaded_orig = None;
        let mut orig_err = String::new();

        if want_orig
            && let Some(orig_url) = info.origin_image_url.clone()
        {
            match self
                .network
                .picture_with_timeout(orig_url.clone(), Some(&page_url), Duration::from_secs(28))
                .await
            {
                Ok(ok) => downloaded_orig = Some(ok),
                Err(first_orig_err) => {
                    // Single gentle backoff retry on transient/rate-limit errors (never hammer fullimg)
                    let is_hard_quota = first_orig_err.contains("509")
                        || first_orig_err.contains("配额上限")
                        || first_orig_err.contains("配额不足");
                    if !is_hard_quota {
                        tokio::time::sleep(Duration::from_millis(1600)).await;
                        match self
                            .network
                            .picture_with_timeout(orig_url, Some(&page_url), Duration::from_secs(30))
                            .await
                        {
                            Ok(ok) => downloaded_orig = Some(ok),
                            Err(retry_err) => orig_err = retry_err,
                        }
                    } else {
                        orig_err = first_orig_err;
                    }
                }
            }
        }

        let (downloaded, stored_as_orig) = if let Some(ok) = downloaded_orig {
            (ok, true)
        } else if strict_orig && info.origin_image_url.is_some() {
            return Err(format!("严格原图模式已阻止降级：{orig_err}"));
        } else {
            // Either standard mode, prefer_original fallback, or <img id="img"> is already original (no fullimg link)
            let first_timeout = if want_orig {
                Duration::from_secs(22)
            } else if info.skip_hath_key.is_some() {
                Duration::from_secs(7)
            } else {
                Duration::from_secs(18)
            };
            let ok = match self
                .network
                .picture_with_timeout(info.image_url.clone(), Some(&page_url), first_timeout)
                .await
            {
                Ok(ok) => ok,
                Err(first_err) => {
                    if let Some(nl) = info.skip_hath_key.as_deref() {
                        let mut retry_page_url = page_url.clone();
                        retry_page_url.query_pairs_mut().append_pair("nl", nl);
                        if let Ok(html) = self.network.html(retry_page_url.clone()).await {
                            if let Ok(retry_info) = parse_image_page(&retry_page_url, &html) {
                                if let Some(next_nl) = &retry_info.skip_hath_key {
                                    let mut guard = rt.write().await;
                                    guard.skip_hath_keys.insert(page, next_nl.clone());
                                }
                                self.network
                                    .picture_with_timeout(
                                        retry_info.image_url,
                                        Some(&retry_page_url),
                                        Duration::from_secs(22),
                                    )
                                    .await
                                    .map_err(|e| format!("{first_err}；换源重试仍失败：{e}"))?
                            } else {
                                return Err(first_err);
                            }
                        } else {
                            return Err(first_err);
                        }
                    } else {
                        return Err(first_err);
                    }
                }
            };
            // If there was no separate fullimg link on the page, <img id="img"> itself is already the original
            (ok, want_orig && info.origin_image_url.is_none())
        };

        let cached = CachedImage {
            bytes: Arc::new(downloaded.0),
            mime: downloaded.1.to_string(),
        };

        if let Ok(mut mem) = self.page_mem.lock() {
            mem.insert(Self::mem_page_key(gid, page, stored_as_orig), cached.clone());
        }
        let bin_path = self.disk_page_path(gid, page, stored_as_orig);
        self.enqueue_disk_write(bin_path, cached.bytes.clone());

        Ok(cached)
    }

    async fn resolve_ptoken(&self, base: &Url, gid: u64, page: usize) -> Result<String, String> {
        let rt = self.get_or_create_runtime(gid);
        {
            let guard = rt.read().await;
            if let Some(pt) = guard.ptokens.get(&page) {
                return Ok(pt.clone());
            }
        }

        // Need to determine page_size first (if unknown, fetch overview ?p=0)
        let mut page_size = { rt.read().await.page_size };
        if page_size == 0 {
            self.fetch_overview_slice(base, gid, 0).await?;
            let guard = rt.read().await;
            if let Some(pt) = guard.ptokens.get(&page) {
                return Ok(pt.clone());
            }
            page_size = guard.page_size.max(20);
        }

        let overview_idx = (page - 1) / page_size;
        self.fetch_overview_slice(base, gid, overview_idx).await?;

        let guard = rt.read().await;
        guard
            .ptokens
            .get(&page)
            .cloned()
            .ok_or_else(|| format!("未能在预览页中找到第 {page} 页的链接。"))
    }

    async fn fetch_overview_slice(
        &self,
        base: &Url,
        gid: u64,
        overview_idx: usize,
    ) -> Result<(), String> {
        let cell = {
            let mut inflight = self
                .inflight_overviews
                .lock()
                .map_err(|_| "预览页锁异常")?;
            inflight
                .entry((gid, overview_idx))
                .or_insert_with(|| Arc::new(OnceCell::new()))
                .clone()
        };
        let _inflight_guard =
            InflightGuard::new(&self.inflight_overviews, (gid, overview_idx), cell.clone());

        let rt = self.get_or_create_runtime(gid);
        let mut url = base.clone();
        if overview_idx > 0 {
            url.query_pairs_mut()
                .append_pair("p", &overview_idx.to_string());
        }

        cell.get_or_init(|| async move {
            let html = self.network.html(url).await?;
            let previews = {
                let doc = Html::parse_document(&html);
                parse_previews(doc.root_element(), base)
            };
            if previews.is_empty() {
                return Err("未能解析画廊预览页，可能网络异常或需要重新登录。".into());
            }
            let mut guard = rt.write().await;
            if overview_idx == 0 && guard.page_size == 0 {
                guard.page_size = previews.len();
            }
            for (p, item) in previews {
                guard.ptokens.insert(p, item.ptoken);
            }
            Ok(())
        })
        .await
        .clone()
    }

    /// Pre-warms the first few pages (e.g. resumePage..+3) the moment a gallery detail opens,
    /// so clicking "开始阅读" shows Page 1 immediately from RAM cache!
    pub fn prewarm_gallery(
        self: &Arc<Self>,
        gallery_url_str: String,
        start_page: usize,
        total: usize,
    ) {
        if total == 0 {
            return;
        }
        let Ok(base) = Url::parse(&gallery_url_str).ok().and_then(gallery_url).ok_or(()) else {
            return;
        };
        let Some((gid, _)) = parse_gallery_id_token(&base) else {
            return;
        };
        let preload_count = self.config.get_settings().preload_count;
        if preload_count == 0 {
            return;
        }
        let start = start_page.clamp(1, total);
        let count = preload_count.min(4);
        for offset in 0..count {
            let p = start + offset;
            if p > total || self.is_page_cached(gid, p) {
                continue;
            }
            let engine = self.clone();
            let url_copy = gallery_url_str.clone();
            tauri::async_runtime::spawn(async move {
                let _ = engine.get_page(&url_copy, p, false, true).await;
            });
        }
    }

    /// Spawns background prefetch tasks for [center+1 ..= center+ahead] and [center-behind .. center]
    pub fn prefetch_around(
        self: &Arc<Self>,
        gallery_url_str: String,
        center_page: usize,
        total: usize,
    ) {
        let settings = self.config.get_settings();
        let ahead = settings.preload_count;
        if ahead == 0 || total == 0 {
            return;
        }
        let Ok(base) = Url::parse(&gallery_url_str).ok().and_then(gallery_url).ok_or(()) else {
            return;
        };
        let Some((gid, _)) = parse_gallery_id_token(&base) else {
            return;
        };

        let mut targets = Vec::new();
        for offset in 1..=ahead {
            let p = center_page + offset;
            if p <= total {
                targets.push(p);
            }
        }
        if center_page > 1 {
            targets.push(center_page - 1);
        }

        for page in targets {
            if self.is_page_cached(gid, page) {
                continue;
            }
            let engine = self.clone();
            let url_copy = gallery_url_str.clone();
            tauri::async_runtime::spawn(async move {
                let _ = engine.get_page(&url_copy, page, false, true).await;
            });
        }
    }

    pub fn stats(&self) -> CacheStats {
        let (disk_bytes, disk_files) = dir_size_count(&self.cache_pages_dir)
            .add(dir_size_count(&self.cache_thumbs_dir))
            .add(dir_size_count(&self.cache_meta_dir));
        let (tb, tc) = self
            .thumb_mem
            .lock()
            .map(|m| (m.total_bytes, m.map.len()))
            .unwrap_or((0, 0));
        let (pb, pc) = self
            .page_mem
            .lock()
            .map(|m| (m.total_bytes, m.map.len()))
            .unwrap_or((0, 0));
        CacheStats {
            disk_bytes,
            disk_files,
            memory_bytes: tb + pb,
            memory_items: tc + pc,
        }
    }

    pub fn clear_cache(&self) -> Result<(), String> {
        if let Ok(mut mem) = self.thumb_mem.lock() {
            mem.clear();
        }
        if let Ok(mut mem) = self.page_mem.lock() {
            mem.clear();
        }
        self.clear_metadata_caches();
        for dir in [&self.cache_pages_dir, &self.cache_thumbs_dir] {
            if dir.exists() {
                let _ = fs::remove_dir_all(dir);
                let _ = fs::create_dir_all(dir);
            }
        }
        Ok(())
    }

    /// Prunes oldest cached files if disk cache exceeds configured limit
    pub fn prune_disk_cache_if_needed(&self) {
        let limit_bytes = self.config.get_settings().cache_limit_mb * 1024 * 1024;
        let mut files: Vec<(PathBuf, u64, std::time::SystemTime)> = Vec::new();
        let mut total = 0u64;
        for root in [&self.cache_pages_dir, &self.cache_thumbs_dir, &self.cache_meta_dir] {
            collect_files(root, &mut files, &mut total);
        }
        if total <= limit_bytes {
            return;
        }
        files.sort_by_key(|(_, _, mtime)| *mtime);
        let target = (limit_bytes as f64 * 0.75) as u64;
        for (path, size, _) in files {
            if total <= target {
                break;
            }
            if fs::remove_file(&path).is_ok() {
                total = total.saturating_sub(size);
            }
        }
    }
}

trait TupleAdd {
    fn add(self, other: Self) -> Self;
}
impl TupleAdd for (u64, usize) {
    fn add(self, other: Self) -> Self {
        (self.0 + other.0, self.1 + other.1)
    }
}

fn dir_size_count(dir: &Path) -> (u64, usize) {
    let mut bytes = 0u64;
    let mut count = 0usize;
    if let Ok(entries) = fs::read_dir(dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                let (b, c) = dir_size_count(&path);
                bytes += b;
                count += c;
            } else if let Ok(meta) = entry.metadata() {
                bytes += meta.len();
                count += 1;
            }
        }
    }
    (bytes, count)
}

fn collect_files(
    dir: &Path,
    out: &mut Vec<(PathBuf, u64, std::time::SystemTime)>,
    total: &mut u64,
) {
    if let Ok(entries) = fs::read_dir(dir) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                collect_files(&path, out, total);
            } else if let Ok(meta) = entry.metadata() {
                let len = meta.len();
                *total += len;
                let mtime = meta.modified().unwrap_or(std::time::UNIX_EPOCH);
                out.push((path, len, mtime));
            }
        }
    }
}

pub fn fnv1a64(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        hash ^= b as u64;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    hash
}
