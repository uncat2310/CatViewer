use crate::{
    cache::ImageCacheEngine,
    config::{atomic_write_bytes, atomic_write_json},
    gallery::{Gallery, gallery_url, image_url},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, HashMap},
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
        })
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
        atomic_write_json(&self.path, &*entries)?;
        Ok(result)
    }

    pub fn remove_history(&self, url: &str) -> Result<Option<Entry>, String> {
        let mut entries = self.entries.lock().map_err(|_| "本地书架暂不可用")?;
        let mut updated = None;
        if let Some(entry) = entries.get_mut(url) {
            entry.page = 0;
            if entry.favorite {
                updated = Some(entry.clone());
            } else {
                entries.remove(url);
            }
            atomic_write_json(&self.path, &*entries)?;
        }
        Ok(updated)
    }

    pub fn clear_history(&self) -> Result<Vec<Entry>, String> {
        let mut entries = self.entries.lock().map_err(|_| "本地书架暂不可用")?;
        entries.retain(|_, entry| {
            entry.page = 0;
            entry.favorite
        });
        atomic_write_json(&self.path, &*entries)?;
        let mut list: Vec<_> = entries.values().cloned().collect();
        list.sort_by_key(|entry| std::cmp::Reverse(entry.visited));
        Ok(list)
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
        })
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
        let initial_done = count_downloaded_pages(&self.downloads_dir, gid, total);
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
            let _ = atomic_write_json(&self.meta_path, &*items);
        }
        let _ = app.emit("download-progress", &item);

        if initial_done >= total {
            return Ok(item);
        }

        let manager = self.clone();
        let gallery_url_str = gallery.url.clone();

        tauri::async_runtime::spawn(async move {
            let gallery_dir = manager.downloads_dir.join(gid.to_string());
            let _ = fs::create_dir_all(&gallery_dir);

            let mut queue: std::collections::VecDeque<usize> = (1..=total)
                .filter(|&page| {
                    !fs::metadata(cache.download_page_path(gid, page)).is_ok_and(|m| m.len() > 0)
                })
                .collect();

            let workers = cache.download_concurrency();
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
                    let img = match cache_c.get_page(&url_c, page, false, true).await {
                        Ok(ok) => ok,
                        Err(first_err) if !flag_c.load(Ordering::SeqCst) => {
                            // Never hammer the server if quota/509 limit is reached
                            if first_err.contains("509")
                                || first_err.contains("配额上限")
                                || first_err.contains("配额不足")
                            {
                                return Err((page, first_err));
                            }
                            if gentle_pacing || first_err.contains("429") || first_err.contains("限流") {
                                tokio::time::sleep(std::time::Duration::from_millis(2000)).await;
                            }
                            if flag_c.load(Ordering::SeqCst) {
                                return Ok(0);
                            }
                            // Automatic single retry via alternate H@H node (?nl=)
                            cache_c
                                .get_page(&url_c, page, true, true)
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
                if let Some(page) = queue.pop_front() {
                    spawn_next(&mut join_set, page);
                } else {
                    break;
                }
            }

            while let Some(res) = join_set.join_next().await {
                if cancel_flag.load(Ordering::SeqCst) {
                    join_set.abort_all();
                    manager.set_status_if_current(
                        &app,
                        gid,
                        &cancel_flag,
                        "paused",
                        completed,
                        "",
                        true,
                        true,
                    );
                    return;
                }
                match res {
                    Ok(Ok(0)) => {}
                    Ok(Ok(_page)) => {
                        completed += 1;
                        let should_flush = completed.is_multiple_of(5) || completed >= total;
                        manager.set_status_if_current(
                            &app,
                            gid,
                            &cancel_flag,
                            "downloading",
                            completed,
                            "",
                            should_flush,
                            false,
                        );
                        if failed_err.is_empty()
                            && let Some(next_page) = queue.pop_front() {
                                spawn_next(&mut join_set, next_page);
                            }
                    }
                    Ok(Err((page, e))) => {
                        if failed_err.is_empty() {
                            failed_err = format!("第 {page} 页失败：{e}");
                        }
                        queue.clear();
                    }
                    Err(e) => {
                        if failed_err.is_empty() {
                            failed_err = format!("下载任务异常：{e}");
                        }
                        queue.clear();
                    }
                }
            }

            if cancel_flag.load(Ordering::SeqCst) {
                manager.set_status_if_current(
                    &app,
                    gid,
                    &cancel_flag,
                    "paused",
                    completed,
                    "",
                    true,
                    true,
                );
            } else if !failed_err.is_empty() {
                manager.set_status_if_current(
                    &app,
                    gid,
                    &cancel_flag,
                    "failed",
                    completed,
                    &failed_err,
                    true,
                    true,
                );
            } else {
                manager.set_status_if_current(
                    &app,
                    gid,
                    &cancel_flag,
                    "completed",
                    total,
                    "",
                    true,
                    true,
                );
            }
        });

        Ok(item)
    }

    pub fn pause(&self, app: &AppHandle, gid: u64) -> Result<(), String> {
        if let Ok(flags) = self.cancel_flags.lock()
            && let Some(flag) = flags.get(&gid) {
                flag.store(true, Ordering::SeqCst);
            }
        let completed = self
            .items
            .lock()
            .ok()
            .and_then(|m| m.get(&gid).map(|i| i.completed))
            .unwrap_or(0);
        self.set_status(app, gid, "paused", completed, "", true);
        Ok(())
    }

    pub fn delete(&self, app: &AppHandle, gid: u64) -> Result<(), String> {
        if let Ok(mut flags) = self.cancel_flags.lock()
            && let Some(flag) = flags.remove(&gid) {
                flag.store(true, Ordering::SeqCst);
            }
        {
            let mut items = self.items.lock().map_err(|_| "下载列表锁异常")?;
            items.remove(&gid);
            let _ = atomic_write_json(&self.meta_path, &*items);
        }
        let dir = self.downloads_dir.join(gid.to_string());
        if dir.exists() {
            let _ = fs::remove_dir_all(&dir);
        }
        let _ = app.emit("download-removed", gid);
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn set_status_if_current(
        &self,
        app: &AppHandle,
        gid: u64,
        cancel_flag: &Arc<AtomicBool>,
        status: &str,
        completed: usize,
        error: &str,
        persist: bool,
        remove_flag: bool,
    ) {
        let updated = {
            let Ok(mut flags) = self.cancel_flags.lock() else {
                return;
            };
            if !flags.get(&gid).is_some_and(|f| Arc::ptr_eq(f, cancel_flag)) {
                return;
            }
            if remove_flag {
                flags.remove(&gid);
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
            let cloned = item.clone();
            if persist {
                let _ = atomic_write_json(&self.meta_path, &*items);
            }
            cloned
        };
        let _ = app.emit("download-progress", &updated);
    }

    fn set_status(
        &self,
        app: &AppHandle,
        gid: u64,
        status: &str,
        completed: usize,
        error: &str,
        persist: bool,
    ) {
        let updated = {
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
            let cloned = item.clone();
            if persist {
                let _ = atomic_write_json(&self.meta_path, &*items);
            }
            cloned
        };
        let _ = app.emit("download-progress", &updated);
    }
}

fn count_downloaded_pages(downloads_dir: &Path, gid: u64, total: usize) -> usize {
    let dir = downloads_dir.join(gid.to_string());
    let mut count = 0;
    for p in 1..=total {
        if fs::metadata(dir.join(format!("{p}.bin"))).is_ok_and(|m| m.len() > 0) {
            count += 1;
        }
    }
    count
}

fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64
}
