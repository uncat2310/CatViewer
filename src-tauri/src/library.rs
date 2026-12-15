use crate::{
    cache::ImageCacheEngine,
    config::{atomic_write_bytes, atomic_write_json_bytes},
    export::page_files,
    gallery::{Gallery, gallery_url, image_url},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
};
use tauri::{AppHandle, Emitter};
use url::Url;

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Entry {
    pub gallery: Gallery,
    pub favorite: bool,
    pub page: usize,
    pub total: usize,
    pub visited: u64,
}

pub struct Library {
    path: PathBuf,
    entries: Mutex<BTreeMap<String, Entry>>,
    io_lock: Mutex<()>,
}

/// Serialize after taking the writer lock so a late writer cannot replace newer progress
/// with an older snapshot. Readers may access the map while the file is written.
fn persist<T: Serialize>(path: &Path, writer: &Mutex<()>, data: &Mutex<T>) -> Result<(), String> {
    let _io = writer.lock().map_err(|_| "本地写入锁异常")?;
    let bytes = {
        let current = data.lock().map_err(|_| "本地记录暂不可用")?;
        serde_json::to_vec(&*current).map_err(|e| format!("序列化失败：{e}"))?
    };
    atomic_write_json_bytes(path, &bytes)
}

impl Library {
    pub fn open(path: PathBuf) -> Result<Self, String> {
        let entries = match fs::read(&path) {
            Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or_default(),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => BTreeMap::new(),
            Err(e) => return Err(format!("无法打开本地书架：{e}")),
        };
        Ok(Self {
            path,
            entries: Mutex::new(entries),
            io_lock: Mutex::new(()),
        })
    }

    pub fn get(&self, url: &str) -> Option<Entry> {
        self.entries.lock().ok()?.get(url).cloned()
    }

    pub fn list(&self) -> Result<Vec<Entry>, String> {
        let entries = self.entries.lock().map_err(|_| "本地书架暂不可用")?;
        let mut list: Vec<_> = entries.values().cloned().collect();
        list.sort_by_key(|entry| std::cmp::Reverse(entry.visited));
        Ok(list)
    }

    pub fn update(
        &self,
        mut gallery: Gallery,
        favorite: Option<bool>,
        page: Option<usize>,
        total: Option<usize>,
    ) -> Result<Entry, String> {
        if favorite.is_none() && page.is_none() {
            return Err("没有需要保存的更改".into());
        }
        if page == Some(0) || page.is_some_and(|n| n > 100_000) {
            return Err("无效的页码".into());
        }
        gallery.url = Url::parse(&gallery.url)
            .ok()
            .and_then(gallery_url)
            .ok_or("无效的画廊链接")?
            .into();
        gallery.title = gallery.title.chars().take(600).collect();
        gallery.category = gallery.category.chars().take(80).collect();
        gallery.cover = gallery
            .cover
            .filter(|url| Url::parse(url).is_ok_and(|u| image_url(&u)));

        let result = {
            let mut entries = self.entries.lock().map_err(|_| "本地书架暂不可用")?;
            let url_key = gallery.url.clone();
            let entry = entries.entry(url_key.clone()).or_insert_with(|| Entry {
                gallery: gallery.clone(),
                favorite: false,
                page: 0,
                total: gallery.pages,
                visited: 0,
            });
            entry.gallery = gallery;
            if let Some(t) = total.filter(|&n| n > 0) {
                entry.total = t;
                entry.gallery.pages = t;
            }
            if let Some(flag) = favorite {
                entry.favorite = flag;
                if flag && entry.visited == 0 {
                    entry.visited = now_ms();
                }
            }
            if let Some(p) = page {
                entry.page = p;
                entry.visited = now_ms();
            }
            let result = entry.clone();
            if !result.favorite && result.page == 0 {
                entries.remove(&url_key);
            }
            result
        };
        persist(&self.path, &self.io_lock, &self.entries)?;
        Ok(result)
    }

    pub fn apply_sync(
        &self,
        records: impl Iterator<Item = crate::history_sync::Record>,
        before: &[Entry],
        cutoff: u64,
    ) -> Result<bool, String> {
        let mut changed = false;
        let baseline: HashMap<_, _> = before
            .iter()
            .map(|e| (e.gallery.url.as_str(), (e.page, e.visited)))
            .collect();
        {
            let mut entries = self.entries.lock().map_err(|_| "书库暂不可用")?;
            for r in records {
                let old = entries.get(&r.url);
                if old.map(|e| (e.page, e.visited)) != baseline.get(r.url.as_str()).copied() {
                    continue;
                }
                if old.is_some_and(|e| e.page > 0 && !r.newer(e.visited, e.page)) {
                    if r.page > 0
                        && let Some(e) = entries.get_mut(&r.url)
                    {
                        if let Some(m) = r.meta {
                            changed |= m.apply(&mut e.gallery);
                        }
                        if e.total == 0 && r.pages > 0 {
                            e.total = r.pages;
                            e.gallery.pages = r.pages;
                            changed = true;
                        }
                    }
                    continue;
                }
                if r.page == 0 {
                    if let Some(entry) = entries.get_mut(&r.url).filter(|e| e.page > 0) {
                        if entry.favorite {
                            entry.page = 0;
                        } else {
                            entries.remove(&r.url);
                        }
                        changed = true;
                    }
                    continue;
                }
                let u = Url::parse(&r.url).map_err(|_| "画廊地址错误")?;
                let (gid, token) =
                    crate::gallery::parse_gallery_id_token(&u).ok_or("画廊地址错误")?;
                let mut gallery = old.map(|e| e.gallery.clone()).unwrap_or_else(|| Gallery {
                    url: r.url.clone(),
                    gid,
                    token: token.to_owned(),
                    title: r.title,
                    cover: None,
                    category: String::new(),
                    posted: String::new(),
                    pages: r.pages,
                    rating: 0.0,
                    uploader: String::new(),
                    language: String::new(),
                    tags: vec![],
                    highlights: vec![],
                    list_tags: vec![],
                });
                if let Some(m) = r.meta {
                    m.apply(&mut gallery);
                }
                if gallery.pages == 0 {
                    gallery.pages = r.pages;
                }
                let favorite = old.is_some_and(|e| e.favorite);
                changed = true;
                entries.insert(
                    r.url,
                    Entry {
                        favorite,
                        page: r.page,
                        total: gallery.pages,
                        visited: r.at,
                        gallery,
                    },
                );
            }
            if cutoff > 0 {
                entries.retain(|url, entry| {
                    if entry.page > 0
                        && entry.visited <= cutoff
                        && baseline.get(url.as_str()) == Some(&(entry.page, entry.visited))
                    {
                        entry.page = 0;
                        changed = true;
                        return entry.favorite;
                    }
                    true
                });
            }
        }
        if changed {
            persist(&self.path, &self.io_lock, &self.entries)?;
        }
        Ok(changed)
    }

    pub fn remove_history(&self, url: &str) -> Result<Option<Entry>, String> {
        let updated = {
            let mut entries = self.entries.lock().map_err(|_| "本地书架暂不可用")?;
            let Some(entry) = entries.get_mut(url) else {
                return Ok(None);
            };
            if entry.favorite {
                entry.page = 0;
                Some(entry.clone())
            } else {
                entries.remove(url);
                None
            }
        };
        persist(&self.path, &self.io_lock, &self.entries)?;
        Ok(updated)
    }

    pub fn clear_history(&self) -> Result<Vec<Entry>, String> {
        {
            let mut entries = self.entries.lock().map_err(|_| "本地书架暂不可用")?;
            entries.retain(|_, entry| {
                entry.page = 0;
                entry.favorite
            });
        }
        persist(&self.path, &self.io_lock, &self.entries)?;
        self.list()
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct DownloadItem {
    pub gallery: Gallery,
    pub total: usize,
    pub completed: usize,
    /// "queued" | "downloading" | "paused" | "completed" | "failed"
    pub status: String,
    pub error: String,
    pub updated_at: u64,
}

pub struct DownloadManager {
    meta_path: PathBuf,
    downloads_dir: PathBuf,
    items: Mutex<BTreeMap<u64, DownloadItem>>,
    cancel_flags: Mutex<HashMap<u64, Arc<AtomicBool>>>,
    io_lock: Mutex<()>,
}

impl DownloadManager {
    pub fn open(data_dir: &Path) -> Result<Self, String> {
        let downloads_dir = data_dir.join("downloads");
        fs::create_dir_all(&downloads_dir).map_err(|e| format!("无法创建下载目录：{e}"))?;
        let meta_path = data_dir.join("downloads.json");
        let mut items: BTreeMap<u64, DownloadItem> = match fs::read(&meta_path) {
            Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or_default(),
            Err(_) => BTreeMap::new(),
        };
        // Any task that was interrupted mid-download becomes paused on restart
        for item in items.values_mut() {
            if item.status == "downloading" || item.status == "queued" {
                item.status = "paused".to_string();
            }
        }
        Ok(Self {
            meta_path,
            downloads_dir,
            items: Mutex::new(items),
            cancel_flags: Mutex::new(HashMap::new()),
            io_lock: Mutex::new(()),
        })
    }

    fn save_progress(&self) {
        let _ = persist(&self.meta_path, &self.io_lock, &self.items);
    }

    pub fn list(&self) -> Vec<DownloadItem> {
        let guard = self.items.lock().expect("downloads mutex");
        let mut list: Vec<_> = guard.values().cloned().collect();
        list.sort_by_key(|i| std::cmp::Reverse(i.updated_at));
        list
    }

    pub fn start_download(
        self: &Arc<Self>,
        app: AppHandle,
        cache: Arc<ImageCacheEngine>,
        gallery: Gallery,
        total: usize,
    ) -> Result<DownloadItem, String> {
        if total == 0 {
            return Err("无法确定画廊总页数。".into());
        }
        let gid = gallery.gid;
        let gallery_dir = self.downloads_dir.join(gid.to_string());
        let existing_pages: HashSet<usize> = page_files(&gallery_dir, total, false)
            .map(|(p, _)| p)
            .collect();
        let initial_done = existing_pages.len();
        let cancel_flag = Arc::new(AtomicBool::new(false));
        {
            let mut flags = self.cancel_flags.lock().map_err(|_| "下载标志锁异常")?;
            let prev = if initial_done >= total {
                flags.remove(&gid)
            } else {
                flags.insert(gid, cancel_flag.clone())
            };
            if let Some(old) = prev {
                old.store(true, Ordering::SeqCst);
            }
        }
        let item = DownloadItem {
            gallery: gallery.clone(),
            total,
            completed: initial_done,
            status: if initial_done >= total {
                "completed".to_string()
            } else {
                "downloading".to_string()
            },
            error: String::new(),
            updated_at: now_ms(),
        };

        {
            let mut items = self.items.lock().map_err(|_| "下载列表锁异常")?;
            items.insert(gid, item.clone());
        }
        self.save_progress();
        let _ = app.emit("download-progress", &item);

        if initial_done >= total {
            return Ok(item);
        }

        let manager = self.clone();
        let gallery_url_str = gallery.url.clone();

        tauri::async_runtime::spawn(async move {
            let _ = tokio::fs::create_dir_all(&gallery_dir).await;

            // Pull only the next page per available worker, even for very long galleries.
            let mut queue = (1..=total).filter(|page| !existing_pages.contains(page));

            let workers = cache.download_window();
            let gentle_pacing = cache.wants_original();
            let mut join_set: tokio::task::JoinSet<Result<usize, (usize, String)>> =
                tokio::task::JoinSet::new();
            let mut failed_err = String::new();
            let mut completed = initial_done;

            let spawn_next = |set: &mut tokio::task::JoinSet<Result<usize, (usize, String)>>,
                              page: usize| {
                let cache_c = cache.clone();
                let url_c = gallery_url_str.clone();
                let flag_c = cancel_flag.clone();
                set.spawn(async move {
                    if flag_c.load(Ordering::SeqCst) {
                        return Ok(0);
                    }
                    let dl_bin = cache_c.download_page_path(gid, page);
                    let img = match cache_c.download_page(&url_c, page, false).await {
                        Ok(ok) => ok,
                        Err(first_err) if !flag_c.load(Ordering::SeqCst) => {
                            // Never hammer the server if quota/509 limit is reached
                            if first_err.contains("509")
                                || first_err.contains("配额上限")
                                || first_err.contains("配额不足")
                            {
                                return Err((page, first_err));
                            }
                            if gentle_pacing
                                || first_err.contains("429")
                                || first_err.contains("限流")
                            {
                                tokio::time::sleep(std::time::Duration::from_millis(2000)).await;
                            }
                            if flag_c.load(Ordering::SeqCst) {
                                return Ok(0);
                            }
                            // Automatic single retry via alternate H@H node (?nl=)
                            cache_c
                                .download_page(&url_c, page, true)
                                .await
                                .map_err(|e| (page, e))?
                        }
                        Err(e) => return Err((page, e)),
                    };
                    if flag_c.load(Ordering::SeqCst) {
                        return Ok(0);
                    }
                    let bytes = img.bytes.clone();
                    let flag_write = flag_c.clone();
                    let wrote = tokio::task::spawn_blocking(move || {
                        if flag_write.load(Ordering::SeqCst) {
                            return false;
                        }
                        atomic_write_bytes(&dl_bin, &bytes).is_ok()
                    })
                    .await
                    .unwrap_or(false);
                    if flag_c.load(Ordering::SeqCst) {
                        return Ok(0);
                    }
                    if gentle_pacing {
                        tokio::time::sleep(std::time::Duration::from_millis(240)).await;
                    }
                    if wrote {
                        Ok(page)
                    } else {
                        Err((page, "写入本地磁盘失败".to_string()))
                    }
                });
            };

            while join_set.len() < workers {
                if let Some(page) = queue.next() {
                    spawn_next(&mut join_set, page);
                } else {
                    break;
                }
            }

            while let Some(res) = join_set.join_next().await {
                if cancel_flag.load(Ordering::SeqCst) {
                    join_set.abort_all();
                    manager.update_status(
                        &app,
                        gid,
                        Some((&cancel_flag, true)),
                        "paused",
                        completed,
                        "",
                        true,
                    );
                    return;
                }
                match res {
                    Ok(Ok(0)) => {}
                    Ok(Ok(_page)) => {
                        completed += 1;
                        // The final status always flushes, so avoid rewriting downloads.json twice.
                        let should_flush = completed.is_multiple_of(5) && completed < total;
                        manager.update_status(
                            &app,
                            gid,
                            Some((&cancel_flag, false)),
                            "downloading",
                            completed,
                            "",
                            should_flush,
                        );
                        if failed_err.is_empty()
                            && let Some(next_page) = queue.next()
                        {
                            spawn_next(&mut join_set, next_page);
                        }
                    }
                    Ok(Err((page, e))) => {
                        if failed_err.is_empty() {
                            failed_err = format!("第 {page} 页失败：{e}");
                        }
                    }
                    Err(e) => {
                        if failed_err.is_empty() {
                            failed_err = format!("下载任务异常：{e}");
                        }
                    }
                }
            }

            let (final_status, final_done, final_err) = if cancel_flag.load(Ordering::SeqCst) {
                ("paused", completed, "")
            } else if !failed_err.is_empty() {
                ("failed", completed, failed_err.as_str())
            } else {
                ("completed", total, "")
            };
            manager.update_status(
                &app,
                gid,
                Some((&cancel_flag, true)),
                final_status,
                final_done,
                final_err,
                true,
            );
        });

        Ok(item)
    }

    pub fn pause(&self, app: &AppHandle, gid: u64) -> Result<(), String> {
        if let Ok(flags) = self.cancel_flags.lock()
            && let Some(flag) = flags.get(&gid)
        {
            flag.store(true, Ordering::SeqCst);
        }
        let completed = self
            .items
            .lock()
            .ok()
            .and_then(|m| m.get(&gid).map(|i| i.completed))
            .unwrap_or(0);
        self.update_status(app, gid, None, "paused", completed, "", true);
        Ok(())
    }

    pub async fn delete(&self, app: &AppHandle, gid: u64) -> Result<(), String> {
        if let Ok(mut flags) = self.cancel_flags.lock()
            && let Some(flag) = flags.remove(&gid)
        {
            flag.store(true, Ordering::SeqCst);
        }
        {
            let mut items = self.items.lock().map_err(|_| "下载列表锁异常")?;
            items.remove(&gid);
        }
        self.save_progress();
        let dir = self.downloads_dir.join(gid.to_string());
        let _ = tokio::task::spawn_blocking(move || {
            if dir.exists() {
                let _ = fs::remove_dir_all(&dir);
            }
        })
        .await;
        let _ = app.emit("download-removed", gid);
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn update_status(
        &self,
        app: &AppHandle,
        gid: u64,
        expected_flag: Option<(&Arc<AtomicBool>, bool)>,
        status: &str,
        completed: usize,
        error: &str,
        persist: bool,
    ) {
        let updated = {
            if let Some((cancel_flag, remove_flag)) = expected_flag {
                let Ok(mut flags) = self.cancel_flags.lock() else {
                    return;
                };
                if !flags.get(&gid).is_some_and(|f| Arc::ptr_eq(f, cancel_flag)) {
                    return;
                }
                if remove_flag {
                    flags.remove(&gid);
                }
            }
            let Ok(mut items) = self.items.lock() else {
                return;
            };
            let Some(item) = items.get_mut(&gid) else {
                return;
            };
            item.status = status.to_string();
            item.completed = completed;
            item.error = error.to_string();
            item.updated_at = now_ms();
            item.clone()
        };
        if persist {
            self.save_progress();
        }
        let _ = app.emit("download-progress", &updated);
    }
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}
