use crate::{
    config::{ConfigStore, atomic_write_bytes},
    export::page_files,
    gallery::{
        Catalog, Detail, ImagePageInfo, PRIVATE, detect_image_mime, gallery_url, make_page_url,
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
    sync::{Arc, Mutex, RwLock, atomic::{AtomicU64, Ordering}, mpsc},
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
    map: HashMap<String, (u64, CachedImage)>,
    order: VecDeque<(u64, String)>,
    seq: u64,
    total_bytes: usize,
}

impl MemoryLru {
    fn new(max_bytes: usize) -> Self {
        Self {
            max_bytes,
            map: HashMap::new(),
            order: VecDeque::new(),
            seq: 0,
            total_bytes: 0,
        }
    }

    fn contains(&self, key: &str) -> bool {
        self.map.contains_key(key)
    }

    fn compact_if_needed(&mut self) {
        if self.order.len() > self.map.len() * 4 + 64 {
            let map = &self.map;
            self.order
                .retain(|(stamp, k)| map.get(k).is_some_and(|(cur, _)| cur == stamp));
        }
    }

    fn evict_until(&mut self, target_bytes: usize) {
        while self.total_bytes > target_bytes {
            let Some((stamp, evict_key)) = self.order.pop_front() else {
                break;
            };
            if self
                .map
                .get(&evict_key)
                .is_some_and(|(cur, _)| *cur == stamp)
                && let Some((_, removed)) = self.map.remove(&evict_key)
            {
                self.total_bytes = self.total_bytes.saturating_sub(removed.bytes.len());
            }
        }
    }

    fn get(&mut self, key: &str) -> Option<CachedImage> {
        let entry = self.map.get_mut(key)?;
        self.seq = self.seq.wrapping_add(1);
        entry.0 = self.seq;
        let item = entry.1.clone();
        self.order.push_back((self.seq, key.to_string()));
        self.compact_if_needed();
        Some(item)
    }

    fn insert(&mut self, key: String, item: CachedImage) {
        let size = item.bytes.len();
        if size > self.max_bytes / 2 {
            return;
        }
        if let Some((_, old)) = self.map.remove(&key) {
            self.total_bytes = self.total_bytes.saturating_sub(old.bytes.len());
        }
        self.evict_until(self.max_bytes.saturating_sub(size));
        self.seq = self.seq.wrapping_add(1);
        self.total_bytes += size;
        self.order.push_back((self.seq, key.clone()));
        self.map.insert(key, (self.seq, item));
        self.compact_if_needed();
    }

    fn remove(&mut self, key: &str) {
        if let Some((_, old)) = self.map.remove(key) {
            self.total_bytes = self.total_bytes.saturating_sub(old.bytes.len());
        }
    }

    fn clear(&mut self) {
        self.map.clear();
        self.order.clear();
        self.total_bytes = 0;
    }

    fn set_limit(&mut self, max_bytes: usize) {
        self.max_bytes = max_bytes.max(4 * 1024 * 1024);
        self.evict_until(self.max_bytes);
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

#[derive(Clone, Copy, PartialEq, Eq)]
enum PageUse {
    Reader,
    Prefetch,
    Download,
}

// A settings change must not join an in-flight request allowed to use a lower quality.
#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum PageQuality {
    Standard,
    PreferOriginal,
    StrictOriginal,
}

impl From<&str> for PageQuality {
    fn from(value: &str) -> Self {
        match value {
            "prefer_original" => Self::PreferOriginal,
            "strict_original" => Self::StrictOriginal,
            _ => Self::Standard,
        }
    }
}

impl PageQuality {
    fn lookahead(self, requested: usize) -> usize {
        requested.min(match self {
            Self::Standard => 6,
            Self::PreferOriginal => 2,
            Self::StrictOriginal => 1,
        })
    }
}

type InflightCell = Arc<OnceCell<Result<CachedImage, String>>>;
type OverviewCell = Arc<OnceCell<Result<(), String>>>;
type DetailCell = Arc<OnceCell<Result<Detail, String>>>;
type CatalogCell = Arc<OnceCell<Result<Catalog, String>>>;

fn acquire_inflight<K: Eq + std::hash::Hash + Clone, V>(
    map: &Mutex<HashMap<K, Arc<OnceCell<V>>>>,
    key: K,
    force_replace: bool,
) -> (Arc<OnceCell<V>>, InflightGuard<'_, K, OnceCell<V>>) {
    let cell = {
        let mut guard = map.lock().expect("inflight lock");
        if force_replace {
            guard.remove(&key);
        }
        guard
            .entry(key.clone())
            .or_insert_with(|| Arc::new(OnceCell::new()))
            .clone()
    };
    let cleanup = InflightGuard::new(map, key, cell.clone());
    (cell, cleanup)
}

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
    inflight_pages: Mutex<HashMap<(u64, usize, PageQuality), InflightCell>>,
    inflight_thumbs: Mutex<HashMap<String, InflightCell>>,
    inflight_overviews: Mutex<HashMap<(u64, usize), OverviewCell>>,
    inflight_details: Mutex<HashMap<String, DetailCell>>,
    inflight_catalogs: Mutex<HashMap<String, CatalogCell>>,
    disk_writer: mpsc::SyncSender<(PathBuf, Arc<Vec<u8>>, bool)>,
    /// Dedicated high-concurrency pool for homepage covers & detail preview sprites over HTTP/2
    thumb_slots: Arc<Semaphore>,
    /// Dedicated pool for active user-facing full-resolution reader pages
    active_slots: Arc<Semaphore>,
    /// Separate pool for background prefetching so it never starves active reads (hot-swappable on settings change)
    prefetch_slots: RwLock<Arc<Semaphore>>,
    // A new turn supersedes queued work, but never cancels a shared transfer.
    prefetch_epoch: AtomicU64,
    read_ahead_slots: RwLock<Arc<Semaphore>>,
    download_metadata: Semaphore,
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
            inflight_catalogs: Mutex::new(HashMap::new()),
            disk_writer: tx,
            thumb_slots: Arc::new(Semaphore::new(18)),
            active_slots: Arc::new(Semaphore::new(8)),
            prefetch_slots: RwLock::new(Arc::new(Semaphore::new(conc))),
            prefetch_epoch: AtomicU64::new(0),
            read_ahead_slots: RwLock::new(Arc::new(Semaphore::new(
                PageQuality::from(settings.image_quality.as_str()).lookahead(conc),
            ))),
            download_metadata: Semaphore::new(6),
        })
    }

    pub fn apply_concurrency(&self, concurrency: usize) {
        let conc = concurrency.clamp(1, 10);
        self.prefetch_epoch.fetch_add(1, Ordering::Relaxed);
        if let Ok(mut guard) = self.prefetch_slots.write() {
            *guard = Arc::new(Semaphore::new(conc));
        }
        if let Ok(mut guard) = self.read_ahead_slots.write() {
            *guard = Arc::new(Semaphore::new(self.quality().lookahead(conc)));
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

    pub fn metadata_key(&self, url: &str) -> String {
        let session = self.config.get_session();
        let scope = format!("{}|{}", session.ipb_member_id, session.sk);
        format!("{url}|{:016x}", fnv1a64(scope.as_bytes()))
    }

    fn meta_disk_path(&self, prefix: &str, key: &str) -> PathBuf {
        self.cache_meta_dir
            .join(format!("{prefix}_{:016x}.json", fnv1a64(key.as_bytes())))
    }

    async fn get_cached_meta<T>(
        &self,
        cache: &Mutex<TtlMap<T>>,
        prefix: &str,
        key: &str,
    ) -> Option<T>
    where
        T: Clone + serde::de::DeserializeOwned + Send + 'static,
    {
        let ttl = self.meta_ttl();
        if let Some(hit) = cache.lock().ok()?.get(key, ttl) {
            return Some(hit);
        }
        let path = self.meta_disk_path(prefix, key);
        let disk_hit: T = tokio::task::spawn_blocking(move || {
            let meta = fs::metadata(&path).ok()?;
            let modified = meta.modified().ok()?;
            let age = std::time::SystemTime::now().duration_since(modified).ok()?;
            if age > ttl {
                return None;
            }
            let bytes = fs::read(&path).ok()?;
            serde_json::from_slice(&bytes).ok()
        })
        .await
        .ok()??;
        if let Ok(mut c) = cache.lock() {
            c.insert(key.to_string(), disk_hit.clone());
        }
        Some(disk_hit)
    }

    fn put_cached_meta<T: Clone + Serialize>(
        &self,
        cache: &Mutex<TtlMap<T>>,
        prefix: &str,
        key: String,
        val: T,
    ) {
        if let Ok(bytes) = serde_json::to_vec(&val) {
            let path = self.meta_disk_path(prefix, &key);
            let _ = self.disk_writer.try_send((path, Arc::new(bytes), true));
        }
        if let Ok(mut c) = cache.lock() {
            c.insert(key, val);
        }
    }

    pub fn memory_catalog(&self, key: &str) -> Option<Catalog> {
        let ttl = self.meta_ttl();
        self.catalog_cache.lock().ok()?.get(key, ttl)
    }

    pub async fn get_cached_catalog(&self, key: &str) -> Option<Catalog> {
        self.get_cached_meta(&self.catalog_cache, "c", key).await
    }

    pub fn put_cached_catalog(&self, key: String, cat: Catalog) {
        self.put_cached_meta(&self.catalog_cache, "c", key, cat);
    }

    pub async fn get_cached_detail(&self, key: &str) -> Option<Detail> {
        let detail = self.get_cached_meta(&self.detail_cache, "d", key).await?;
        // After a restart, disk metadata already contains the page links needed by the reader.
        self.merge_detail(&detail, false).await;
        Some(detail)
    }

    pub fn put_cached_detail(&self, key: String, detail: Detail) {
        self.put_cached_meta(&self.detail_cache, "d", key, detail);
    }

    pub fn acquire_catalog_cell(
        &self,
        key: &str,
        force_replace: bool,
    ) -> (CatalogCell, InflightGuard<'_, String, OnceCell<Result<Catalog, String>>>) {
        acquire_inflight(&self.inflight_catalogs, key.to_string(), force_replace)
    }

    pub fn acquire_detail_cell(
        &self,
        key: &str,
        force_replace: bool,
    ) -> (DetailCell, InflightGuard<'_, String, OnceCell<Result<Detail, String>>>) {
        acquire_inflight(&self.inflight_details, key.to_string(), force_replace)
    }

    pub fn clear_metadata_caches(&self) {
        self.prefetch_epoch.fetch_add(1, Ordering::Relaxed);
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

    fn evict_meta_matching<T: Clone>(
        &self,
        cache: &Mutex<TtlMap<T>>,
        prefix: &str,
        pred: impl Fn(&str) -> bool,
    ) {
        if let Ok(mut c) = cache.lock() {
            let keys: Vec<String> = c.map.keys().filter(|k| pred(k)).cloned().collect();
            for k in &keys {
                c.map.remove(k);
                let _ = fs::remove_file(self.meta_disk_path(prefix, k));
            }
            c.order.retain(|k| !pred(k));
        }
    }

    /// Selectively invalidates favorites.php catalog entries and a specific gallery's detail cache
    /// so cloud favorite edits reflect immediately without flushing unrelated feed caches.
    pub fn invalidate_folder_lists(&self) {
        self.evict_meta_matching(&self.catalog_cache, "c", |k| k.contains("favorites.php"));
        // Also clear default favorites.php disk files in case they were only on disk
        for base in [
            "https://e-hentai.org/favorites.php",
            "https://exhentai.org/favorites.php",
        ] {
            let urls = std::iter::once(base.to_owned())
                .chain((0u8..=9).map(|slot| format!("{base}?favcat={slot}")));
            for url in urls {
                let _ = fs::remove_file(self.meta_disk_path("c", &self.metadata_key(&url)));
                let sep = if url.contains('?') { '&' } else { '?' };
                for order in ["fs_f", "fs_p"] {
                    let key = format!("{url}{sep}inline_set={order}");
                    let _ = fs::remove_file(self.meta_disk_path("c", &self.metadata_key(&key)));
                }
            }
        }
    }

    pub fn invalidate_cloud_favorite_caches(&self, gallery_url: &str) {
        self.invalidate_folder_lists();
        self.evict_meta_matching(&self.detail_cache, "d", |k| k.starts_with(gallery_url));
        let _ = fs::remove_file(self.meta_disk_path("d", &self.metadata_key(gallery_url)));
    }

    /// Registers parsed gallery detail previews & metadata into the runtime cache
    pub async fn seed_detail(&self, detail: &Detail) {
        self.merge_detail(detail, true).await;
    }

    async fn merge_detail(&self, detail: &Detail, fresh: bool) {
        let rt = self.get_or_create_runtime(detail.gallery.gid);
        let mut guard = rt.write().await;
        if detail.total > 0 && (fresh || guard.total == 0) {
            guard.total = detail.total;
        }
        if detail.page_size > 0
            && detail.current_overview_page == 0
            && (fresh || guard.page_size == 0)
        {
            guard.page_size = detail.page_size;
        }
        for (&page, item) in &detail.previews {
            if fresh {
                guard.ptokens.insert(page, item.ptoken.clone());
            } else {
                guard
                    .ptokens
                    .entry(page)
                    .or_insert_with(|| item.ptoken.clone());
            }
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

    fn quality(&self) -> PageQuality {
        self.config.get_settings().image_quality.as_str().into()
    }

    pub fn wants_original(&self) -> bool {
        self.quality() != PageQuality::Standard
    }

    pub fn download_concurrency(&self) -> usize {
        let s = self.config.get_settings();
        if PageQuality::from(s.image_quality.as_str()) != PageQuality::Standard {
            // Gentle concurrency in original mode avoids triggering E-Hentai fullimg burst limits
            s.concurrency.clamp(1, 3)
        } else {
            s.concurrency.clamp(1, 8)
        }
    }

    pub fn download_window(&self) -> usize {
        let workers = self.download_concurrency();
        if self.wants_original() || workers == 1 || self.config.get_settings().concurrency > workers {
            workers
        } else {
            workers + workers.min(4)
        }
    }

    fn disk_thumb_path(&self, url: &str) -> PathBuf {
        let h = format!("{:016x}", fnv1a64(url.as_bytes()));
        self.cache_thumbs_dir.join(format!("{h}.bin"))
    }

    fn read_disk_image_sync(bin_path: &Path) -> Option<CachedImage> {
        let bytes = fs::read(bin_path).ok()?;
        if bytes.is_empty() {
            return None;
        }
        let mime = detect_image_mime(&bytes).unwrap_or("image/jpeg").to_string();
        Some(CachedImage {
            bytes: Arc::new(bytes),
            mime,
        })
    }

    async fn read_disk_image_async(bin_path: PathBuf) -> Option<CachedImage> {
        tokio::task::spawn_blocking(move || Self::read_disk_image_sync(&bin_path))
            .await
            .ok()
            .flatten()
    }

    fn enqueue_disk_write(&self, bin_path: PathBuf, bytes: Arc<Vec<u8>>) {
        let _ = self.disk_writer.try_send((bin_path, bytes, false));
    }

    // A typical turn only adds one page to the prefetch window. Probing those exact
    // filenames avoids walking both directories, and remains correct after external edits.
    fn missing_pages(&self, gid: u64, mut pending: Vec<usize>, originals_only: bool) -> Vec<usize> {
        let folder = gid.to_string();
        let downloads = self.downloads_dir.join(&folder);
        let pages = self.cache_pages_dir.join(folder);
        // One newly exposed page is the usual case. Skip folder probes there.
        let single = pending.len() == 1;
        let cached = single || pages.is_dir();
        let offline = single || downloads.is_dir();
        let present = |path| fs::metadata(path).is_ok_and(|m| m.is_file() && m.len() > 0);
        pending.retain(|page| {
            let file = format!("{page}.bin");
            !(cached && !originals_only && present(pages.join(&file))
                || offline && present(downloads.join(&file))
                || cached && present(pages.join(format!("{page}_orig.bin"))))
        });
        pending
    }

    pub fn cached_pages_list(&self, gid: u64, total: usize) -> Vec<usize> {
        let cap = total.min(5000);
        let folder = gid.to_string();
        let mut found = vec![false; cap + 1];
        // Report only pages load_page can serve without another network request.
        let quality = self.quality();
        for (page, _) in page_files(&self.downloads_dir.join(&folder), cap, false) {
            found[page] = true;
        }
        for (page, file) in page_files(&self.cache_pages_dir.join(folder), cap, true) {
            if quality == PageQuality::Standard || file.file_name().to_string_lossy().ends_with("_orig.bin") {
                found[page] = true;
            }
        }

        // Also include hot RAM pages not yet flushed to disk
        let prefix = format!("p:{gid}:");
        if let Ok(mem) = self.page_mem.lock() {
            for k in mem.map.keys() {
                if let Some(rest) = k.strip_prefix(&prefix)
                    && (quality == PageQuality::Standard || rest.ends_with(":o")
                        || (quality == PageQuality::PreferOriginal && rest.ends_with(":fallback")))
                    && let Some(num_part) = rest.split(':').next()
                    && let Ok(p) = num_part.parse::<usize>()
                    && p >= 1
                    && p <= cap
                {
                    found[p] = true;
                }
            }
        }

        found
            .into_iter()
            .enumerate()
            .filter_map(|(page, hit)| hit.then_some(page))
            .collect()
    }

    pub fn prewarm_covers(self: &Arc<Self>, catalog: &Catalog, limit: usize) {
        self.prewarm_thumbs(
            catalog
                .galleries
                .iter()
                .take(limit)
                .filter_map(|g| g.cover.as_deref()),
            &catalog.current_url,
        );
    }

    pub fn prewarm_thumbs<'a>(
        self: &Arc<Self>,
        urls: impl IntoIterator<Item = &'a str>,
        referer: &str,
    ) {
        let mut seen = HashSet::new();
        let referer = Arc::<str>::from(referer);
        for url in urls {
            if url.is_empty() || !seen.insert(url) {
                continue;
            }
            let mkey = Self::mem_thumb_key(url);
            if self.thumb_mem.lock().is_ok_and(|m| m.contains(&mkey)) {
                continue;
            }
            let engine = self.clone();
            let referer = referer.clone();
            let url = url.to_owned();
            tauri::async_runtime::spawn(async move {
                let _ = engine.get_thumbnail(&url, Some(&referer)).await;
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
            && let Some(hit) = mem.get(&mkey)
        {
            return Ok(hit);
        }

        let (cell, _inflight_guard) =
            acquire_inflight(&self.inflight_thumbs, thumb_url.to_string(), false);
        cell.get_or_init(|| async move {
            let bin_path = self.disk_thumb_path(thumb_url);
            let cached = if let Some(hit) = Self::read_disk_image_async(bin_path.clone()).await {
                hit
            } else {
                let _permit = self
                    .thumb_slots
                    .acquire()
                    .await
                    .map_err(|_| "缩略图服务暂不可用")?;
                let referer = referer_url.and_then(|s| Url::parse(s).ok());
                let (bytes, mime) = self.network.picture(parsed, referer.as_ref()).await?;
                let bytes = Arc::new(bytes);
                self.enqueue_disk_write(bin_path, bytes.clone());
                CachedImage {
                    bytes,
                    mime: mime.to_string(),
                }
            };
            if let Ok(mut mem) = self.thumb_mem.lock() {
                mem.insert(mkey, cached.clone());
            }
            Ok(cached)
        })
        .await
        .clone()
    }

    /// Consult memory first, then share one disk read and network fallback between readers.
    pub async fn get_page(
        self: &Arc<Self>,
        gallery_url_str: &str,
        page: usize,
        force_reload: bool,
        is_prefetch: bool,
    ) -> Result<CachedImage, String> {
        // Never publish a page as in-flight while waiting behind speculative work.
        // A visible page can then use the reader pool immediately.
        let _slot = if is_prefetch {
            Some(self.background_slots()?.acquire_owned().await.map_err(|_| "预读队列已关闭")?)
        } else {
            None
        };
        let usage = if is_prefetch { PageUse::Prefetch } else { PageUse::Reader };
        self.load_page(gallery_url_str, page, force_reload, usage).await
    }

    fn background_slots(&self) -> Result<Arc<Semaphore>, String> {
        self.prefetch_slots.read().map(|s| s.clone()).map_err(|_| "下载队列锁异常".into())
    }

    pub async fn download_page(
        self: &Arc<Self>, url: &str, page: usize, force_reload: bool,
    ) -> Result<CachedImage, String> {
        self.load_page(url, page, force_reload, PageUse::Download).await
    }

    async fn load_page(
        self: &Arc<Self>, gallery_url_str: &str, page: usize, force_reload: bool, usage: PageUse,
    ) -> Result<CachedImage, String> {
        let base = Url::parse(gallery_url_str)
            .ok()
            .and_then(gallery_url)
            .ok_or("无效的画廊地址")?;
        let (gid, _) = parse_gallery_id_token(&base).ok_or("无效的画廊 ID")?;
        if page == 0 || page > 100_000 {
            return Err("无效的页码".into());
        }

        let quality = self.quality();
        let want_orig = quality != PageQuality::Standard;
        let standard = Self::mem_page_key(gid, page, false);
        let original = Self::mem_page_key(gid, page, true);
        if let Ok(mut mem) = self.page_mem.lock() {
            if force_reload {
                mem.remove(&standard);
                mem.remove(&original);
                mem.remove(&format!("{standard}:fallback"));
            } else if let Some(hit) = mem.get(&original) {
                return Ok(hit);
            } else if usage != PageUse::Download && quality == PageQuality::PreferOriginal
                && let Some(hit) = mem.get(&format!("{standard}:fallback"))
            {
                return Ok(hit);
            } else if !want_orig && let Some(hit) = mem.get(&standard) {
                return Ok(hit);
            }
        }

        let (cell, _guard) =
            acquire_inflight(&self.inflight_pages, (gid, page, quality), force_reload);
        cell.get_or_init(|| async move {
            let dl = self.download_page_path(gid, page);
            let orig = self.disk_page_path(gid, page, true);
            let std = self.disk_page_path(gid, page, false);
            let disk_hit = tokio::task::spawn_blocking(move || {
                if force_reload {
                    let _ = fs::remove_file(std);
                    let _ = fs::remove_file(orig);
                    return None;
                }
                if let Some(hit) = Self::read_disk_image_sync(&dl) {
                    return Some((hit, want_orig));
                }
                if let Some(hit) = Self::read_disk_image_sync(&orig) {
                    return Some((hit, true));
                }
                if want_orig {
                    None
                } else {
                    Self::read_disk_image_sync(&std).map(|hit| (hit, false))
                }
            })
            .await
            .ok()
            .flatten();

            if let Some((hit, is_original)) = disk_hit {
                if let Ok(mut mem) = self.page_mem.lock() {
                    mem.insert(if is_original { original } else { standard }, hit.clone());
                }
                return Ok(hit);
            }
            self.fetch_page_from_network(&base, gid, page, force_reload, quality, usage)
                .await
        })
        .await
        .clone()
    }

    async fn html_image_info(
        &self,
        rt: &tokio::sync::RwLock<GalleryRuntime>,
        page_url: &Url,
        skip: Option<&str>,
    ) -> Result<ImagePageInfo, String> {
        let mut fetch = page_url.clone();
        if let Some(nl) = skip {
            fetch.query_pairs_mut().append_pair("nl", nl);
        }
        let html = self.network.html(fetch).await?;
        let parsed = parse_image_page(page_url, &html)?;
        if let Some(key) = &parsed.showkey {
            rt.write().await.showkey = Some(key.clone());
        }
        Ok(parsed)
    }

    async fn fetch_page_from_network(
        &self,
        base: &Url,
        gid: u64,
        page: usize,
        use_nl_immediately: bool,
        quality: PageQuality,
        usage: PageUse,
    ) -> Result<CachedImage, String> {
        let slots = if usage == PageUse::Download {
            self.background_slots()?
        } else {
            self.active_slots.clone()
        };
        let overlap = usage == PageUse::Download && quality == PageQuality::Standard;
        let gate = if overlap { &self.download_metadata } else { slots.as_ref() };
        let permit = if usage == PageUse::Prefetch {
            None // already admitted before creating the shared page cell
        } else {
            Some(gate.acquire().await.map_err(|_| "下载队列已关闭")?)
        };
        let ptoken = self.resolve_ptoken(base, gid, page).await?;
        let page_url = make_page_url(base, gid, page, &ptoken);
        let is_private = base.host_str() == Some(PRIVATE);

        let rt = self.get_or_create_runtime(gid);
        let (mut showkey, gate) = {
            let state = rt.read().await;
            (state.showkey.clone(), state.showkey_gate.clone())
        };
        let mut info = None;

        // The first HTML request publishes its key before the next prefetch enters.
        if showkey.is_none() && !use_nl_immediately {
            // Avoid serialising a foreground page behind a slow speculative HTML lookup.
            let _guard = if usage == PageUse::Reader {
                tokio::time::timeout(Duration::from_millis(350), gate.lock()).await.ok()
            } else {
                Some(gate.lock().await)
            };
            showkey = rt.read().await.showkey.clone();
            if showkey.is_none() {
                info = Some(self.html_image_info(&rt, &page_url, None).await?);
            }
        }

        if !use_nl_immediately && let Some(sk) = showkey {
            let prev_url = rt
                .read()
                .await
                .ptokens
                .get(&(page - 1))
                .map(|pt| make_page_url(base, gid, page - 1, pt));
            let api = self.network.showpage_api(is_private, gid, page, &ptoken, &sk, prev_url.as_ref());
            let response = if usage == PageUse::Download {
                api.await
            } else {
                tokio::time::timeout(Duration::from_secs(4), api)
                    .await
                    .unwrap_or_else(|_| Err("页面索引超时".into()))
            };
            if let Ok(json) = response {
                info = parse_showpage_api(base, &json).ok();
            }
        }

        let info = match info {
            Some(info) => info,
            None => {
                let skip = if use_nl_immediately {
                    rt.read().await.skip_hath_keys.get(&page).cloned()
                } else {
                    None
                };
                self.html_image_info(&rt, &page_url, skip.as_deref())
                    .await?
            }
        };

        if let Some(nl) = &info.skip_hath_key {
            let mut guard = rt.write().await;
            guard.skip_hath_keys.insert(page, nl.clone());
        }

        let _image_permit = if overlap {
            drop(permit);
            Some(slots.acquire().await.map_err(|_| "下载队列已关闭")?)
        } else {
            permit
        };

        // Download according to image_quality ("standard" | "prefer_original" | "strict_original")
        let want_orig = quality != PageQuality::Standard;
        let strict_orig = quality == PageQuality::StrictOriginal;

        let mut downloaded_orig = None;
        let mut orig_err = String::new();

        let interactive_preferred = quality == PageQuality::PreferOriginal && usage != PageUse::Download;
        if want_orig
            && let Some(orig_url) = info.origin_image_url.clone()
        {
            let result = if interactive_preferred {
                self.network.reader_original(orig_url.clone(), &page_url).await
            } else {
                self.network
                    .picture_with_timeout(orig_url.clone(), Some(&page_url), Duration::from_secs(28))
                    .await
            };
            match result {
                Ok(ok) => downloaded_orig = Some(ok),
                Err(first_orig_err) => {
                    // Single gentle backoff retry on transient/rate-limit errors (never hammer fullimg)
                    let is_hard_quota = first_orig_err.contains("509")
                        || first_orig_err.contains("配额上限")
                        || first_orig_err.contains("配额不足");
                    if interactive_preferred && (first_orig_err.contains("HTTP 429") || first_orig_err.contains("HTTP 503") || first_orig_err.contains("（429）")) {
                        return Err(first_orig_err);
                    }
                    if !interactive_preferred && !is_hard_quota {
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
            let first_timeout = if want_orig && !interactive_preferred {
                Duration::from_secs(22)
            } else if info.skip_hath_key.is_some() {
                Duration::from_secs(7)
            } else {
                Duration::from_secs(18)
            };
            let image = if interactive_preferred && info.origin_image_url.is_none() {
                self.network.reader_original(info.image_url.clone(), &page_url).await
            } else {
                self.network
                    .picture_with_timeout(info.image_url.clone(), Some(&page_url), first_timeout)
                    .await
            };
            let ok = match image {
                Ok(ok) => ok,
                Err(first_err) => {
                    let Some(nl) = info.skip_hath_key.as_deref() else {
                        return Err(first_err);
                    };
                    let mut retry_page_url = page_url.clone();
                    retry_page_url.query_pairs_mut().append_pair("nl", nl);
                    let retry_info = self
                        .html_image_info(&rt, &retry_page_url, None)
                        .await
                        .map_err(|_| first_err.clone())?;
                    if let Some(next_nl) = retry_info.skip_hath_key {
                        rt.write().await.skip_hath_keys.insert(page, next_nl);
                    }
                    self.network
                        .picture_with_timeout(
                            retry_info.image_url,
                            Some(&retry_page_url),
                            Duration::from_secs(22),
                        )
                        .await
                        .map_err(|e| format!("{first_err}；换源重试仍失败：{e}"))?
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
            // A successful fallback is reusable in this session, never as a strict original.
            let mut key = Self::mem_page_key(gid, page, stored_as_orig);
            if !stored_as_orig && quality == PageQuality::PreferOriginal {
                key.push_str(":fallback");
            }
            mem.insert(key, cached.clone());
        }
        // The download manager commits its own atomic copy. Don't queue another full disk write.
        if usage != PageUse::Download {
            let bin_path = self.disk_page_path(gid, page, stored_as_orig);
            self.enqueue_disk_write(bin_path, cached.bytes.clone());
        }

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
        let (cell, _inflight_guard) =
            acquire_inflight(&self.inflight_overviews, (gid, overview_idx), false);

        let rt = self.get_or_create_runtime(gid);
        let mut url = base.clone();
        if overview_idx > 0 {
            url.query_pairs_mut()
                .append_pair("p", &overview_idx.to_string());
        }

        cell.get_or_init(|| async move {
            let html = self.network.html(url).await?;
            let base_c = base.clone();
            let previews = tokio::task::spawn_blocking(move || {
                let doc = Html::parse_document(&html);
                parse_previews(doc.root_element(), &base_c)
            })
            .await
            .map_err(|e| format!("解析预览页异常：{e}"))?;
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

    fn spawn_prefetch_pages(
        self: &Arc<Self>,
        gallery_url_str: String,
        targets: impl Iterator<Item = usize>,
        resume: Option<usize>,
        rapid: bool,
    ) {
        let Some(base) = Url::parse(&gallery_url_str).ok().and_then(gallery_url) else {
            return;
        };
        let Some((gid, _)) = parse_gallery_id_token(&base) else {
            return;
        };
        let quality = self.quality();
        let orig = quality != PageQuality::Standard;
        let epoch = self.prefetch_epoch.fetch_add(1, Ordering::Relaxed).wrapping_add(1);
        // Fast zero-syscall filter against hot RAM LRU and active inflight requests
        let pending: Vec<usize> = {
            let mem = self.page_mem.lock().ok();
            let inflight = self.inflight_pages.lock().ok();
            targets
                .filter(|&p| {
                    let in_mem = mem.as_ref().is_some_and(|m| {
                        m.contains(&Self::mem_page_key(gid, p, true))
                            || (!orig && m.contains(&Self::mem_page_key(gid, p, false)))
                            || (quality == PageQuality::PreferOriginal && m.contains(&format!("p:{gid}:{p}:fallback")))
                    });
                    let in_flight = inflight
                        .as_ref()
                        .is_some_and(|f| f.contains_key(&(gid, p, quality)));
                    !in_mem && !in_flight
                })
                .collect()
        };
        if pending.is_empty() {
            return;
        }
        let engine = self.clone();
        tauri::async_runtime::spawn(async move {
            // Supersede the old queue immediately, but let a burst of page turns
            // settle before spending bandwidth on pages beyond the visible spread.
            if rapid {
                tokio::time::sleep(Duration::from_millis(300)).await;
                if engine.prefetch_epoch.load(Ordering::Relaxed) != epoch {
                    return;
                }
            }
            let check = engine.clone();
            let Ok(missing) =
                tokio::task::spawn_blocking(move || check.missing_pages(gid, pending, orig)).await
            else {
                return;
            };
            let Ok(slots) = engine.background_slots() else { return };
            let Ok(budget) = engine.read_ahead_slots.read().map(|s| s.clone()) else { return };
            for page in missing {
                if engine.prefetch_epoch.load(Ordering::Relaxed) != epoch {
                    break;
                }
                let Ok(ahead) = budget.clone().acquire_owned().await else { break };
                let Ok(permit) = slots.clone().acquire_owned().await else { break };
                if engine.prefetch_epoch.load(Ordering::Relaxed) != epoch || engine.quality() != quality {
                    break;
                }
                let e = engine.clone();
                let u = gallery_url_str.clone();
                let transfer = async move {
                    let _permits = (ahead, permit);
                    let _ = e.load_page(&u, page, false, PageUse::Prefetch).await;
                };
                if Some(page) == resume {
                    transfer.await;
                } else {
                    tauri::async_runtime::spawn(transfer);
                }
            }
        });
    }

    /// Pre-warm the resume page when opening details.
    pub fn prewarm_gallery(
        self: &Arc<Self>,
        gallery_url_str: String,
        start_page: usize,
        total: usize,
    ) {
        let preload_count = self.config.get_settings().preload_count;
        if total == 0 || preload_count == 0 {
            return;
        }
        let start = start_page.clamp(1, total);
        // Warm the resume page first. Do not let several full-size downloads
        // race the first page for the gallery key or the available bandwidth.
        let count = preload_count.min(1 + self.quality().lookahead(3));
        self.spawn_prefetch_pages(gallery_url_str, (start..=total).take(count), Some(start), false);
    }

    /// Spawns background prefetch tasks for [center+1 ..= center+ahead] and [center-1]
    pub fn prefetch_around(
        self: &Arc<Self>,
        gallery_url_str: String,
        center_page: usize,
        total: usize,
        rapid: bool,
    ) {
        let ahead = self.config.get_settings().preload_count;
        if ahead == 0 || total == 0 {
            return;
        }
        let start = center_page.clamp(1, total);
        let ahead_pages = (start..=total).skip(1).take(ahead);
        self.spawn_prefetch_pages(
            gallery_url_str,
            ahead_pages.chain((start > 1).then_some(start - 1)),
            None,
            rapid,
        );
    }

    pub fn stats(&self) -> CacheStats {
        self.scan_cache(|_, _| {})
    }

    fn scan_cache(&self, mut visit: impl FnMut(fs::DirEntry, fs::Metadata)) -> CacheStats {
        let mut disk_bytes = 0u64;
        let mut disk_files = 0usize;
        for root in [&self.cache_pages_dir, &self.cache_thumbs_dir, &self.cache_meta_dir] {
            walk_files(root, &mut |entry, meta| {
                disk_bytes += meta.len();
                disk_files += 1;
                visit(entry, meta);
            });
        }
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
    pub fn prune_disk_cache_if_needed(&self) -> CacheStats {
        let limit = self.config.get_settings().cache_limit_mb * 1024 * 1024;
        let mut files = Vec::new();
        let mut stats = self.scan_cache(|entry, meta| {
            let mtime = meta.modified().unwrap_or(std::time::UNIX_EPOCH);
            files.push((entry.path(), meta.len(), mtime));
        });
        if stats.disk_bytes > limit {
            files.sort_unstable_by_key(|(_, _, mtime)| *mtime);
            for (path, size, _) in files {
                if stats.disk_bytes <= limit * 3 / 4 {
                    break;
                }
                if fs::remove_file(&path).is_ok() {
                    stats.disk_bytes -= size;
                    stats.disk_files -= 1;
                }
            }
        }
        stats
    }
}

fn walk_files(dir: &Path, visit: &mut impl FnMut(fs::DirEntry, fs::Metadata)) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        // Directory enumeration already supplies metadata on Windows. Only construct
        // paths for subdirectories and pruning, never for counting individual files.
        if let Ok(meta) = entry.metadata() {
            if meta.is_dir() {
                walk_files(&entry.path(), visit);
            } else if meta.is_file() {
                visit(entry, meta);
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

#[cfg(test)]
#[path = "cache_tests.rs"]
mod cache_tests;
