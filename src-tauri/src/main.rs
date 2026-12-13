#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod auth;
mod cache;
mod config;
mod export;
mod gallery;
mod library;
mod net;
mod updater;
#[cfg(test)]
mod tests;

use auth::{BrowserSyncInfo, SyncServerState};
use cache::{CacheStats, ImageCacheEngine};
use config::{AppSettings, ConfigStore, SessionSummary};
use export::ExportResult;
use gallery::{
    ArchiveInfo, Catalog, CloudFavOptions, CloudFavUpdateResult, Detail, Gallery, ImageQuotaInfo,
    PRIVATE, PUBLIC, gallery_url, parse_gallery_id_token, site_url,
};
use library::{DownloadItem, DownloadManager, Entry, Library};
use net::{ExProbeResult, Network};
use updater::UpdateInfo;
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, Manager, State, Theme, WindowEvent};
use url::Url;

#[cfg(target_os = "windows")]
mod win_chrome {
    use core::ffi::c_void;

    #[link(name = "dwmapi")]
    unsafe extern "system" {
        fn DwmSetWindowAttribute(
            hwnd: *mut c_void,
            dw_attribute: u32,
            pv_attribute: *const c_void,
            cb_attribute: u32,
        ) -> i32;
    }

    const DWMWA_USE_IMMERSIVE_DARK_MODE: u32 = 20;
    const DWMWA_WINDOW_CORNER_PREFERENCE: u32 = 33;
    const DWMWA_CAPTION_COLOR: u32 = 35;
    const DWMWA_TEXT_COLOR: u32 = 36;
    const DWMWCP_ROUND: u32 = 2;

    pub fn apply(window: &tauri::WebviewWindow, dark: bool, reader_active: bool) {
        let Ok(hwnd) = window.hwnd() else { return };
        let raw_hwnd = hwnd.0;
        let effective_dark = dark || reader_active;
        let dark_flag: u32 = if effective_dark { 1 } else { 0 };
        let corner_pref: u32 = DWMWCP_ROUND;
        // Win32 COLORREF is 0x00BBGGRR:
        let caption_color: u32 = if reader_active {
            0x000E_0B0A
        } else if dark {
            0x0016_1210
        } else {
            0x00F8_F5F4
        };
        let text_color: u32 = caption_color;

        unsafe {
            let _ = DwmSetWindowAttribute(
                raw_hwnd,
                DWMWA_WINDOW_CORNER_PREFERENCE,
                (&corner_pref as *const u32).cast(),
                std::mem::size_of::<u32>() as u32,
            );
            let _ = DwmSetWindowAttribute(
                raw_hwnd,
                DWMWA_USE_IMMERSIVE_DARK_MODE,
                (&dark_flag as *const u32).cast(),
                std::mem::size_of::<u32>() as u32,
            );
            let _ = DwmSetWindowAttribute(
                raw_hwnd,
                DWMWA_CAPTION_COLOR,
                (&caption_color as *const u32).cast(),
                std::mem::size_of::<u32>() as u32,
            );
            let _ = DwmSetWindowAttribute(
                raw_hwnd,
                DWMWA_TEXT_COLOR,
                (&text_color as *const u32).cast(),
                std::mem::size_of::<u32>() as u32,
            );
        }
    }
}

fn apply_window_theme(app: &AppHandle, theme_pref: &str, reader_active: bool) -> bool {
    let Some(win) = app.get_webview_window("main") else {
        return false;
    };
    let tauri_theme = if reader_active {
        Some(Theme::Dark)
    } else {
        match theme_pref {
            "light" => Some(Theme::Light),
            "dark" => Some(Theme::Dark),
            _ => None, // Follow OS system theme
        }
    };
    let _ = win.set_theme(tauri_theme);
    let is_dark = match tauri_theme {
        Some(Theme::Dark) => true,
        Some(Theme::Light) => false,
        None => matches!(win.theme().unwrap_or(Theme::Dark), Theme::Dark),
        _ => true,
    };
    #[cfg(target_os = "windows")]
    win_chrome::apply(&win, is_dark, reader_active);
    let bg = if reader_active {
        tauri::window::Color(10, 11, 14, 255)
    } else if is_dark {
        tauri::window::Color(16, 18, 22, 255)
    } else {
        tauri::window::Color(246, 245, 242, 255)
    };
    let _ = win.set_background_color(Some(bg));
    if !reader_active && theme_pref == "system" {
        let _ = app.emit("os-theme-changed", if is_dark { "dark" } else { "light" });
    }
    is_dark
}

struct AppState {
    data_dir: PathBuf,
    config: Arc<ConfigStore>,
    network: Arc<Network>,
    cache: Arc<ImageCacheEngine>,
    library: Arc<Library>,
    downloads: Arc<DownloadManager>,
    sync_server: Arc<SyncServerState>,
    reader_active: Arc<std::sync::atomic::AtomicBool>,
    catalog_prefetch_gen: Arc<std::sync::atomic::AtomicU64>,
}

fn checked_gallery(url: &str) -> Result<Url, String> {
    Url::parse(url).ok().and_then(gallery_url).ok_or_else(|| {
        "请输入有效的 E-Hentai 或 ExHentai 画廊地址，例如 https://e-hentai.org/g/123456/abcdef1234/。"
            .into()
    })
}

fn build_feed_base_url(
    host: &str,
    feed: Option<&str>,
    query: &str,
    cats: Option<u32>,
    favcat: Option<u8>,
) -> Url {
    let path = match feed.unwrap_or("front") {
        "popular" => "/popular",
        "watched" => "/watched",
        "favorites" => "/favorites.php",
        _ => "/",
    };
    let mut u = Url::parse(&format!("https://{host}{path}")).expect("static url");
    if path == "/favorites.php" {
        if let Some(slot) = favcat.filter(|&s| s <= 9) {
            u.query_pairs_mut().append_pair("favcat", &slot.to_string());
        }
    } else if let Some(mask) = cats.filter(|&m| m > 0)
        && (path == "/" || path == "/watched") {
            u.query_pairs_mut().append_pair("f_cats", &mask.to_string());
        }
    if !query.trim().is_empty() {
        u.query_pairs_mut().append_pair("f_search", query.trim());
    }
    u
}

async fn fetch_catalog_url(
    state: &AppState,
    base: Url,
    bypass: bool,
    prewarm_covers: bool,
) -> Result<Catalog, String> {
    let cache_key = base.as_str().to_string();
    let parsed = if !bypass {
        if let Some(hit) = state.cache.get_cached_catalog(&cache_key) {
            hit
        } else {
            let document = state.network.html(base.clone()).await?;
            let cat = gallery::parse_catalog(&base, &document)?;
            state.cache.put_cached_catalog(cache_key, cat.clone());
            cat
        }
    } else {
        let document = state.network.html(base.clone()).await?;
        let cat = gallery::parse_catalog(&base, &document)?;
        state.cache.put_cached_catalog(cache_key, cat.clone());
        cat
    };

    if prewarm_covers {
        let cover_urls: Vec<String> = parsed
            .galleries
            .iter()
            .filter_map(|g| g.cover.clone())
            .collect();
        state
            .cache
            .prewarm_thumbs(cover_urls, Some(base.to_string()));
    }

    Ok(parsed)
}

#[derive(Clone, Debug, serde::Serialize)]
struct CatalogJumpResult {
    catalog: Catalog,
    actual_page: usize,
    approximate: bool,
    discovered: Vec<(usize, String)>,
}

#[tauri::command]
#[allow(clippy::too_many_arguments)]
async fn catalog(
    state: State<'_, AppState>,
    site: String,
    feed: Option<String>,
    query: String,
    cats: Option<u32>,
    favcat: Option<u8>,
    cursor: Option<String>,
    force_refresh: Option<bool>,
) -> Result<Catalog, String> {
    let host = match site.as_str() {
        "public" => PUBLIC,
        "private" => PRIVATE,
        _ => return Err("未知的站点。".into()),
    };

    let base = if let Some(cursor_str) = cursor.filter(|s| !s.is_empty()) {
        let mut parsed = Url::parse(&cursor_str)
            .ok()
            .filter(|u| site_url(u) && u.host_str() == Some(host))
            .ok_or("无效的分页链接。")?;
        parsed.set_fragment(None);
        parsed
    } else {
        build_feed_base_url(host, feed.as_deref(), &query, cats, favcat)
    };

    let prefetch_seq = state
        .catalog_prefetch_gen
        .fetch_add(1, std::sync::atomic::Ordering::SeqCst)
        + 1;
    let cat = fetch_catalog_url(&state, base, force_refresh.unwrap_or(false), true).await?;

    // Quietly prefetch the next page's HTML + top covers in the background so "下一页" opens instantaneously
    if let Some(next_str) = cat.next.clone().filter(|s| !s.is_empty())
        && let Ok(mut next_url) = Url::parse(&next_str)
        && site_url(&next_url)
        && next_url.host_str() == Some(host)
    {
        next_url.set_fragment(None);
        let cache = state.cache.clone();
        let network = state.network.clone();
        let prefetch_gen = state.catalog_prefetch_gen.clone();
        tauri::async_runtime::spawn(async move {
            tokio::time::sleep(std::time::Duration::from_millis(300)).await;
            if prefetch_gen.load(std::sync::atomic::Ordering::SeqCst) != prefetch_seq {
                return;
            }
            let next_key = next_url.as_str().to_string();
            let parsed_next = if let Some(hit) = cache.get_cached_catalog(&next_key) {
                hit
            } else if let Ok(doc) = network.html(next_url.clone()).await {
                if prefetch_gen.load(std::sync::atomic::Ordering::SeqCst) != prefetch_seq {
                    return;
                }
                match gallery::parse_catalog(&next_url, &doc) {
                    Ok(parsed) => {
                        cache.put_cached_catalog(next_key, parsed.clone());
                        parsed
                    }
                    Err(_) => return,
                }
            } else {
                return;
            };
            if prefetch_gen.load(std::sync::atomic::Ordering::SeqCst) != prefetch_seq {
                return;
            }
            let cover_urls: Vec<String> = parsed_next
                .galleries
                .iter()
                .take(16)
                .filter_map(|g| g.cover.clone())
                .collect();
            if !cover_urls.is_empty() {
                cache.prewarm_thumbs(cover_urls, Some(next_url.to_string()));
            }
        });
    }

    Ok(cat)
}

#[tauri::command]
#[allow(clippy::too_many_arguments)]
async fn catalog_jump(
    state: State<'_, AppState>,
    site: String,
    feed: Option<String>,
    query: String,
    cats: Option<u32>,
    favcat: Option<u8>,
    start_cursor: Option<String>,
    start_page: usize,
    target_page: usize,
    total_pages: Option<usize>,
    last_url: Option<String>,
) -> Result<CatalogJumpResult, String> {
    let host = match site.as_str() {
        "public" => PUBLIC,
        "private" => PRIVATE,
        _ => return Err("未知的站点。".into()),
    };
    let target = target_page.max(1);
    let base_first = build_feed_base_url(host, feed.as_deref(), &query, cats, favcat);

    if target == 1 {
        let cat = fetch_catalog_url(&state, base_first.clone(), false, true).await?;
        return Ok(CatalogJumpResult {
            actual_page: 1,
            approximate: false,
            discovered: vec![(1, base_first.to_string())],
            catalog: cat,
        });
    }

    if let (Some(tp), Some(last_str)) = (total_pages, last_url.filter(|s| !s.is_empty()))
        && target >= tp
            && let Ok(mut parsed) = Url::parse(&last_str)
                && site_url(&parsed) && parsed.host_str() == Some(host) {
                    parsed.set_fragment(None);
                    let cat = fetch_catalog_url(&state, parsed.clone(), false, true).await?;
                    return Ok(CatalogJumpResult {
                        actual_page: tp.max(1),
                        approximate: false,
                        discovered: vec![(tp.max(1), parsed.to_string())],
                        catalog: cat,
                    });
                }

    let start_pg = start_page.max(1);
    let diff = target.abs_diff(start_pg);
    let max_hops = 8usize;

    if diff <= max_hops {
        let mut current_url = if let Some(cs) = start_cursor.filter(|s| !s.is_empty()) {
            Url::parse(&cs)
                .ok()
                .filter(|u| site_url(u) && u.host_str() == Some(host))
                .unwrap_or_else(|| base_first.clone())
        } else {
            base_first.clone()
        };
        current_url.set_fragment(None);

        let mut cur_page = start_pg;
        let mut discovered = vec![(cur_page, current_url.to_string())];
        let mut current_cat = fetch_catalog_url(&state, current_url, false, diff == 0).await?;

        let going_forward = target > cur_page;
        for step in 0..diff {
            let next_str = if going_forward {
                current_cat.next.clone()
            } else {
                current_cat.previous.clone()
            };
            let Some(ns) = next_str else {
                break;
            };
            let Ok(mut next_url) = Url::parse(&ns) else {
                break;
            };
            if !site_url(&next_url) || next_url.host_str() != Some(host) {
                break;
            }
            next_url.set_fragment(None);
            cur_page = if going_forward {
                cur_page + 1
            } else {
                cur_page.saturating_sub(1).max(1)
            };
            discovered.push((cur_page, next_url.to_string()));
            let is_final = step + 1 == diff;
            current_cat = fetch_catalog_url(&state, next_url, false, is_final).await?;
        }

        // Ensure covers on the landing page are prewarmed even if we hit the end early
        let cover_urls: Vec<String> = current_cat
            .galleries
            .iter()
            .filter_map(|g| g.cover.clone())
            .collect();
        state
            .cache
            .prewarm_thumbs(cover_urls, Some(current_cat.current_url.clone()));

        return Ok(CatalogJumpResult {
            actual_page: cur_page,
            approximate: false,
            discovered,
            catalog: current_cat,
        });
    }

    // Distant page jump: use E-Hentai's native ?range=1..99 percentage jump in a single request
    let mut range_url = base_first;
    let total_est = total_pages.unwrap_or(target.saturating_mul(2)).max(2);
    let pct = (((target.saturating_sub(1) as f64) / ((total_est.saturating_sub(1)) as f64)) * 100.0)
        .round()
        .clamp(1.0, 99.0) as u32;
    range_url.query_pairs_mut().append_pair("range", &pct.to_string());
    let cat = fetch_catalog_url(&state, range_url.clone(), false, true).await?;
    Ok(CatalogJumpResult {
        actual_page: target.min(total_est),
        approximate: true,
        discovered: vec![(target.min(total_est), range_url.to_string())],
        catalog: cat,
    })
}

async fn load_detail_inner(
    state: &AppState,
    url: &str,
    overview_page: usize,
    force_refresh: bool,
    prewarm_pages: bool,
) -> Result<Detail, String> {
    let base = checked_gallery(url)?;
    let mut fetch_url = base.clone();
    if overview_page > 0 {
        fetch_url
            .query_pairs_mut()
            .append_pair("p", &overview_page.to_string());
    }
    let cache_key = fetch_url.as_str().to_string();

    let parsed = if !force_refresh {
        if let Some(hit) = state.cache.get_cached_detail(&cache_key) {
            hit
        } else {
            let (cell, _inflight_guard) = state.cache.acquire_detail_cell(&cache_key);
            let net = state.network.clone();
            let cache = state.cache.clone();
            let base_c = base.clone();
            let fetch_c = fetch_url.clone();
            let key_c = cache_key.clone();
            cell.get_or_init(|| async move {
                let document = net.html(fetch_c).await?;
                let d = gallery::parse_detail(&base_c, &document, overview_page)?;
                cache.seed_detail(&d).await;
                cache.put_cached_detail(key_c, d.clone());
                Ok(d)
            })
            .await
            .clone()?
        }
    } else {
        let document = state.network.html(fetch_url).await?;
        let d = gallery::parse_detail(&base, &document, overview_page)?;
        state.cache.seed_detail(&d).await;
        state.cache.put_cached_detail(cache_key, d.clone());
        d
    };

    // Immediately pre-warm cover + all unique detail preview sprites/thumbnails in Rust over HTTP/2!
    let mut thumb_urls = Vec::with_capacity(parsed.previews.len() + 1);
    if let Some(cov) = &parsed.gallery.cover {
        thumb_urls.push(cov.clone());
    }
    for item in parsed.previews.values() {
        if let Some(tu) = &item.thumb_url {
            thumb_urls.push(tu.clone());
        }
    }
    state
        .cache
        .prewarm_thumbs(thumb_urls, Some(parsed.gallery.url.clone()));

    if prewarm_pages && overview_page == 0 && parsed.total > 0 {
        let resume_page = state
            .library
            .list()
            .ok()
            .and_then(|list| {
                list.into_iter()
                    .find(|e| e.gallery.url == parsed.gallery.url)
                    .map(|e| e.page)
            })
            .filter(|&pg| pg >= 1 && pg <= parsed.total)
            .unwrap_or(1);
        state
            .cache
            .prewarm_gallery(parsed.gallery.url.clone(), resume_page, parsed.total);
    }

    Ok(parsed)
}

#[tauri::command]
async fn detail(
    state: State<'_, AppState>,
    url: String,
    overview_page: Option<usize>,
    force_refresh: Option<bool>,
) -> Result<Detail, String> {
    load_detail_inner(
        &state,
        &url,
        overview_page.unwrap_or(0),
        force_refresh.unwrap_or(false),
        true,
    )
    .await
}

#[tauri::command]
async fn prefetch_detail(state: State<'_, AppState>, url: String) -> Result<(), String> {
    let _ = load_detail_inner(&state, &url, 0, false, false).await;
    Ok(())
}

#[tauri::command]
async fn prefetch_pages(
    state: State<'_, AppState>,
    url: String,
    page: usize,
    total: usize,
) -> Result<(), String> {
    let base = checked_gallery(&url)?;
    state
        .cache
        .prefetch_around(base.into(), page, total);
    Ok(())
}

#[tauri::command]
fn cached_pages(state: State<'_, AppState>, url: String, total: usize) -> Result<Vec<usize>, String> {
    let base = checked_gallery(&url)?;
    let (gid, _) = parse_gallery_id_token(&base).ok_or("无效的画廊地址")?;
    Ok(state.cache.cached_pages_list(gid, total))
}

#[tauri::command]
fn get_session(state: State<'_, AppState>) -> SessionSummary {
    state.config.get_session().public_summary()
}

#[tauri::command]
fn open_external(url: String) -> Result<(), String> {
    auth::open_in_default_browser(&url)
}

#[tauri::command]
async fn start_browser_sync(
    app: AppHandle,
    state: State<'_, AppState>,
    open_browser: Option<bool>,
) -> Result<BrowserSyncInfo, String> {
    auth::start_browser_sync_server(
        app,
        state.config.clone(),
        state.network.clone(),
        state.sync_server.clone(),
        open_browser.unwrap_or(true),
    )
    .await
}

#[tauri::command]
fn stop_browser_sync(state: State<'_, AppState>) {
    state.sync_server.stop();
}

#[tauri::command]
async fn open_login(
    app: AppHandle,
    state: State<'_, AppState>,
    clear_existing: Option<bool>,
) -> Result<(), String> {
    auth::open_login_window(
        app,
        state.config.clone(),
        state.network.clone(),
        state.data_dir.clone(),
        clear_existing.unwrap_or(false),
    )
    .await
}

#[tauri::command]
async fn refresh_igneous(
    state: State<'_, AppState>,
) -> Result<(SessionSummary, ExProbeResult), String> {
    let res = auth::refresh_ex_igneous(&state.config, &state.network).await?;
    state.cache.clear_metadata_caches();
    Ok(res)
}

#[tauri::command]
async fn import_cookies(
    state: State<'_, AppState>,
    raw_cookie: Option<String>,
    member_id: Option<String>,
    pass_hash: Option<String>,
    igneous: Option<String>,
) -> Result<SessionSummary, String> {
    let summary = auth::import_cookies(
        &state.config,
        &state.network,
        raw_cookie,
        member_id,
        pass_hash,
        igneous,
    )
    .await?;
    state.cache.clear_metadata_caches();
    Ok(summary)
}

#[tauri::command]
fn logout(app: AppHandle, state: State<'_, AppState>) -> Result<SessionSummary, String> {
    if let Some(login_win) = app.get_webview_window("eh-login") {
        let _ = login_win.close();
    }
    let _ = std::fs::remove_dir_all(state.data_dir.join("login-webview"));
    state.config.clear_session()?;
    state.cache.clear_metadata_caches();
    Ok(state.config.get_session().public_summary())
}

#[tauri::command]
fn get_settings(state: State<'_, AppState>) -> AppSettings {
    state.config.get_settings()
}

#[tauri::command]
async fn check_update(state: State<'_, AppState>) -> Result<UpdateInfo, String> {
    updater::check_latest_release(&state.network).await
}

#[tauri::command]
async fn cloud_favorite_options(
    state: State<'_, AppState>,
    url: String,
) -> Result<CloudFavOptions, String> {
    if !state.config.get_session().is_logged_in() {
        return Err("云端收藏需要先登录 E-Hentai 账号，请前往「账号与设置」登录。".into());
    }
    let canonical = checked_gallery(&url)?;
    let (gid, token) = parse_gallery_id_token(&canonical).ok_or("无效的画廊地址。")?;
    let host = canonical.host_str().unwrap_or(PUBLIC);
    let popup_url = Url::parse(&format!(
        "https://{host}/gallerypopups.php?gid={gid}&t={token}&act=addfav"
    ))
    .map_err(|_| "无效的云端收藏请求地址。")?;
    let html = state.network.html(popup_url).await?;
    gallery::parse_fav_popup(&html)
}

#[tauri::command]
async fn cloud_favorite_update(
    state: State<'_, AppState>,
    url: String,
    favcat: Option<u8>,
    note: Option<String>,
    slot_name: Option<String>,
) -> Result<CloudFavUpdateResult, String> {
    if !state.config.get_session().is_logged_in() {
        return Err("云端收藏需要先登录 E-Hentai 账号，请前往「账号与设置」登录。".into());
    }
    let canonical = checked_gallery(&url)?;
    let (gid, token) = parse_gallery_id_token(&canonical).ok_or("无效的画廊地址。")?;
    let host = canonical.host_str().unwrap_or(PUBLIC);
    let popup_url = Url::parse(&format!(
        "https://{host}/gallerypopups.php?gid={gid}&t={token}&act=addfav"
    ))
    .map_err(|_| "无效的云端收藏请求地址。")?;

    let clean_note: String = note
        .unwrap_or_default()
        .trim()
        .chars()
        .take(200)
        .collect();

    let resp_html = if let Some(slot) = favcat {
        let clamped = slot.min(9);
        let slot_str = clamped.to_string();
        state
            .network
            .post_form(
                popup_url.clone(),
                &[
                    ("favcat", slot_str.as_str()),
                    ("favnote", clean_note.as_str()),
                    ("apply", "Add to Favorites"),
                    ("update", "1"),
                ],
                Some(&popup_url),
                "云端收藏",
            )
            .await?
    } else {
        state
            .network
            .post_form(
                popup_url.clone(),
                &[
                    ("favcat", "favdel"),
                    ("favnote", ""),
                    ("apply", "Apply Changes"),
                    ("update", "1"),
                ],
                Some(&popup_url),
                "云端收藏",
            )
            .await?
    };

    let lower = resp_html.to_ascii_lowercase();
    if resp_html.trim().is_empty()
        || lower.contains("requires you to log on")
        || lower.contains("must be logged in")
    {
        return Err("登录态已失效，请重新登录 E-Hentai 账号。".into());
    }
    if lower.contains("invalid gallery") || lower.contains("not found") {
        return Err("目标画廊不存在或已删除，无法更新云端收藏。".into());
    }

    state
        .cache
        .invalidate_cloud_favorite_caches(canonical.as_str());

    let (next_slot, next_name) = match favcat {
        Some(s) => {
            let clamped = s.min(9);
            let label = slot_name
                .map(|v| v.trim().to_string())
                .filter(|v| !v.is_empty())
                .unwrap_or_else(|| format!("Favorites {clamped}"));
            (Some(clamped), label)
        }
        None => (None, String::new()),
    };

    Ok(CloudFavUpdateResult {
        cloud_fav_slot: next_slot,
        cloud_fav_name: next_name,
    })
}

static ARCHIVE_DOWNLOAD_BUSY: AtomicBool = AtomicBool::new(false);

struct ArchiveBusyGuard;
impl Drop for ArchiveBusyGuard {
    fn drop(&mut self) {
        ARCHIVE_DOWNLOAD_BUSY.store(false, Ordering::Release);
    }
}

#[derive(Clone, Debug, serde::Serialize)]
struct ArchiveProgressEvent {
    stage: String, // "requesting" | "downloading" | "done" | "error"
    downloaded: u64,
    total: u64,
    percent: u8,
    message: String,
}

#[derive(Clone, Debug, serde::Serialize)]
struct ArchiveDownloadResult {
    path: String,
    bytes: u64,
}

#[tauri::command]
async fn get_image_quota(state: State<'_, AppState>) -> Result<ImageQuotaInfo, String> {
    if !state.config.get_session().is_logged_in() {
        return Err("查看实时图片配额需要先登录 E-Hentai 账号。".into());
    }
    let home_url = Url::parse("https://e-hentai.org/home.php").expect("static home url");
    let html = state.network.html(home_url).await?;
    gallery::parse_image_limits(&html)
}

#[tauri::command]
async fn reset_image_quota(state: State<'_, AppState>) -> Result<ImageQuotaInfo, String> {
    if !state.config.get_session().is_logged_in() {
        return Err("重置图片配额需要先登录 E-Hentai 账号。".into());
    }
    let home_url = Url::parse("https://e-hentai.org/home.php").expect("static home url");
    let current_html = state.network.html(home_url.clone()).await?;
    let before = gallery::parse_image_limits(&current_html)?;
    if before.mode != "account" {
        return Err("当前为 IP 限额模式，不支持直接重置账号配额（请在网页端查看）。".into());
    }
    if before.current == 0 {
        return Ok(before);
    }
    let after_html = state
        .network
        .post_form(
            home_url.clone(),
            &[("reset_imagelimit", "Reset Limit")],
            Some(&home_url),
            "重置配额",
        )
        .await?;
    gallery::parse_image_limits(&after_html)
}

#[tauri::command]
async fn archive_info(
    state: State<'_, AppState>,
    url: String,
    archiver_url: Option<String>,
) -> Result<ArchiveInfo, String> {
    if !state.config.get_session().is_logged_in() {
        return Err("官方归档原包下载需要先登录 E-Hentai 账号。".into());
    }
    let canonical = checked_gallery(&url)?;
    let arch_url = if let Some(raw) = archiver_url.filter(|s| !s.is_empty())
        && let Ok(parsed) = Url::parse(&raw)
        && site_url(&parsed)
        && parsed.path().ends_with("/archiver.php")
    {
        parsed
    } else {
        let detail_html = state.network.html(canonical.clone()).await?;
        let found = gallery::extract_archiver_url(&canonical, &detail_html)
            .ok_or("未能在画廊页面中找到官方归档入口，请确认已登录并具有访问权限。")?;
        Url::parse(&found)
            .ok()
            .filter(site_url)
            .ok_or("无效的官方归档入口地址。")?
    };

    let html = state.network.html(arch_url.clone()).await?;
    gallery::parse_archiver_page(arch_url.as_str(), &html)
}

#[tauri::command]
#[allow(clippy::too_many_arguments)]
async fn archive_download(
    app: AppHandle,
    state: State<'_, AppState>,
    archiver_url: String,
    dltype: String,
    dlcheck: String,
    title: String,
    gid: u64,
) -> Result<Option<ArchiveDownloadResult>, String> {
    if !state.config.get_session().is_logged_in() {
        return Err("官方归档原包下载需要先登录 E-Hentai 账号。".into());
    }
    let arch_url = Url::parse(&archiver_url)
        .ok()
        .filter(|u| site_url(u) && u.path().ends_with("/archiver.php"))
        .ok_or("无效的官方归档请求地址。")?;
    let clean_type = match dltype.as_str() {
        "org" => "org",
        "res" => "res",
        _ => return Err("不支持的归档类型。".into()),
    };

    if ARCHIVE_DOWNLOAD_BUSY
        .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
        .is_err()
    {
        return Err("已有官方归档下载正在进行中，请等待完成。".into());
    }
    let _busy_guard = ArchiveBusyGuard;

    // Pick save path BEFORE spending GP/Credits so cancelling costs 0!
    let suffix = if clean_type == "org" { "Original" } else { "Resample" };
    let safe_name = format!("{} [{}] ({suffix}).zip", export::sanitize_filename(&title), gid);
    let dest = tokio::task::spawn_blocking(move || {
        export::pick_save_file(
            &safe_name,
            &[
                ("ZIP 压缩包 (*.zip)", "*.zip"),
                ("CBZ 漫画包 (*.cbz)", "*.cbz"),
            ],
            "zip",
        )
    })
    .await
    .map_err(|e| format!("打开保存对话框失败：{e}"))?;

    let Some(dest_path) = dest else {
        return Ok(None);
    };

    let _ = app.emit(
        "archive-progress",
        ArchiveProgressEvent {
            stage: "requesting".into(),
            downloaded: 0,
            total: 0,
            percent: 0,
            message: "正在向 E-Hentai 申请官方归档链接…".into(),
        },
    );

    let post_html = state
        .network
        .post_form(
            arch_url.clone(),
            &[("dltype", clean_type), ("dlcheck", dlcheck.as_str())],
            Some(&arch_url),
            "官方归档",
        )
        .await?;

    let download_url = gallery::parse_archiver_download_url(&arch_url, &post_html)?;

    let mut part_os = dest_path.as_os_str().to_os_string();
    part_os.push(".part");
    let part_path = PathBuf::from(part_os);
    let _ = tokio::fs::remove_file(&part_path).await;

    let mut last_emit = Instant::now();
    let mut last_pct: u8 = 0;
    let app_for_cb = app.clone();

    let bytes = state
        .network
        .stream_archive_to_file(download_url, &part_path, move |downloaded, total| {
            let pct = downloaded
                .saturating_mul(100)
                .checked_div(total)
                .map_or(0, |v| v.min(100) as u8);
            if downloaded == 0
                || pct >= last_pct.saturating_add(1)
                || last_emit.elapsed() >= Duration::from_millis(160)
            {
                last_pct = pct;
                last_emit = Instant::now();
                let _ = app_for_cb.emit(
                    "archive-progress",
                    ArchiveProgressEvent {
                        stage: "downloading".into(),
                        downloaded,
                        total,
                        percent: pct,
                        message: "正在高速下载官方归档压缩包…".into(),
                    },
                );
            }
        })
        .await?;

    let _ = tokio::fs::remove_file(&dest_path).await;
    tokio::fs::rename(&part_path, &dest_path)
        .await
        .map_err(|e| format!("保存归档文件失败：{e}"))?;

    let _ = app.emit(
        "archive-progress",
        ArchiveProgressEvent {
            stage: "done".into(),
            downloaded: bytes,
            total: bytes,
            percent: 100,
            message: "官方归档下载完成！".into(),
        },
    );

    Ok(Some(ArchiveDownloadResult {
        path: dest_path.to_string_lossy().into_owned(),
        bytes,
    }))
}

#[tauri::command]
async fn install_update(
    app: AppHandle,
    state: State<'_, AppState>,
    download_url: String,
    version: String,
    expected_size: u64,
) -> Result<(), String> {
    updater::download_and_install(
        app,
        state.network.clone(),
        state.data_dir.clone(),
        download_url,
        version,
        expected_size,
    )
    .await
}

#[tauri::command]
fn apply_theme_now(app: AppHandle, theme: String) -> String {
    // Runs immediately with zero disk fsync so DWM titlebar flips in the exact same frame as CSS
    let is_dark = apply_window_theme(&app, &theme, false);
    if is_dark {
        "dark".to_string()
    } else {
        "light".to_string()
    }
}

#[tauri::command]
fn save_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    settings: AppSettings,
) -> Result<AppSettings, String> {
    let old = state.config.get_settings();
    let new_proxy = settings.proxy_url.trim().to_string();
    // Validate & build new HTTP client BEFORE persisting settings.json so an invalid proxy never corrupts config
    let next_client = if new_proxy != old.proxy_url {
        Some(state.network.prepare_client(&new_proxy)?)
    } else {
        None
    };

    let saved = state.config.save_settings(settings)?;
    if let Some(client) = next_client {
        state.network.swap_client(client)?;
        state.cache.clear_metadata_caches();
    }
    if saved.theme != old.theme {
        let _ = apply_window_theme(&app, &saved.theme, false);
    }
    if saved.concurrency != old.concurrency {
        state.cache.apply_concurrency(saved.concurrency);
    }
    if saved.mem_cache_mb != old.mem_cache_mb {
        state.cache.apply_memory_limit(saved.mem_cache_mb);
    }
    if saved.cache_limit_mb < old.cache_limit_mb {
        let cache_c = state.cache.clone();
        tauri::async_runtime::spawn(async move {
            let _ = tokio::task::spawn_blocking(move || {
                cache_c.prune_disk_cache_if_needed();
            })
            .await;
        });
    }
    Ok(saved)
}

#[tauri::command]
async fn prune_cache(state: State<'_, AppState>) -> Result<CacheStats, String> {
    let cache = state.cache.clone();
    tokio::task::spawn_blocking(move || {
        cache.prune_disk_cache_if_needed();
        cache.stats()
    })
    .await
    .map_err(|e| format!("清理缓存任务异常：{e}"))
}

#[tauri::command]
fn sync_reader_chrome(app: AppHandle, state: State<'_, AppState>, reader_active: bool) {
    state
        .reader_active
        .store(reader_active, std::sync::atomic::Ordering::SeqCst);
    let theme_pref = state.config.get_settings().theme;
    apply_window_theme(&app, &theme_pref, reader_active);
}

#[tauri::command]
fn show_main_window(app: AppHandle, state: State<'_, AppState>) {
    let theme_pref = state.config.get_settings().theme;
    apply_window_theme(&app, &theme_pref, false);
    if let Some(win) = app.get_webview_window("main") {
        let _ = win.show();
        let _ = win.set_focus();
    }
}

#[tauri::command]
fn cache_stats(state: State<'_, AppState>) -> CacheStats {
    state.cache.stats()
}

#[tauri::command]
fn clear_cache(state: State<'_, AppState>) -> Result<CacheStats, String> {
    state.cache.clear_cache()?;
    Ok(state.cache.stats())
}

#[tauri::command]
fn library_list(state: State<'_, AppState>) -> Result<Vec<Entry>, String> {
    state.library.list()
}

#[tauri::command]
fn library_update(
    state: State<'_, AppState>,
    gallery: Gallery,
    favorite: Option<bool>,
    page: Option<usize>,
    total: Option<usize>,
) -> Result<Entry, String> {
    state.library.update(gallery, favorite, page, total)
}

#[tauri::command]
fn library_remove_history(state: State<'_, AppState>, url: String) -> Result<Option<Entry>, String> {
    state.library.remove_history(&url)
}

#[tauri::command]
fn library_clear_history(state: State<'_, AppState>) -> Result<Vec<Entry>, String> {
    state.library.clear_history()
}

#[tauri::command]
fn download_list(state: State<'_, AppState>) -> Vec<DownloadItem> {
    state.downloads.list()
}

#[tauri::command]
fn download_start(
    app: AppHandle,
    state: State<'_, AppState>,
    gallery: Gallery,
    total: usize,
) -> Result<DownloadItem, String> {
    state
        .downloads
        .start_download(app, state.cache.clone(), gallery, total)
}

#[tauri::command]
fn download_pause(app: AppHandle, state: State<'_, AppState>, gid: u64) -> Result<(), String> {
    state.downloads.pause(&app, gid)
}

#[tauri::command]
fn download_delete(app: AppHandle, state: State<'_, AppState>, gid: u64) -> Result<(), String> {
    state.downloads.delete(&app, gid)
}

#[tauri::command]
async fn export_download_zip(
    state: State<'_, AppState>,
    gid: u64,
) -> Result<Option<ExportResult>, String> {
    let item = state
        .downloads
        .list()
        .into_iter()
        .find(|d| d.gallery.gid == gid)
        .ok_or("未找到该画廊的离线下载记录。")?;

    let safe_name = format!("{} [{}].zip", export::sanitize_filename(&item.gallery.title), gid);
    let downloads_dir = state.data_dir.join("downloads");
    let title = item.gallery.title.clone();
    let url = item.gallery.url.clone();
    let total = item.total;

    tokio::task::spawn_blocking(move || {
        let Some(dest) = export::pick_save_file(
            &safe_name,
            &[
                ("ZIP 压缩包 (*.zip)", "*.zip"),
                ("CBZ 漫画包 (*.cbz)", "*.cbz"),
            ],
            "zip",
        ) else {
            return Ok(None);
        };
        let res = export::export_downloaded_gallery_zip(
            &downloads_dir,
            gid,
            total,
            &title,
            &url,
            &dest,
        )?;
        Ok(Some(res))
    })
    .await
    .map_err(|e| format!("导出任务异常：{e}"))?
}

#[tauri::command]
async fn save_reader_page(
    state: State<'_, AppState>,
    url: String,
    page: usize,
    title: String,
) -> Result<Option<String>, String> {
    let img = state.cache.get_page(&url, page, false, false).await?;
    let ext = export::mime_to_ext(&img.mime);
    let safe_name = format!("{}_p{:03}.{ext}", export::sanitize_filename(&title), page);
    let bytes = img.bytes.clone();

    tokio::task::spawn_blocking(move || {
        let filter_pattern = format!("*.{ext}");
        let filter_label = format!("图片文件 (*.{ext})");
        let Some(dest) = export::pick_save_file(
            &safe_name,
            &[(&filter_label, &filter_pattern), ("所有文件 (*.*)", "*.*")],
            ext,
        ) else {
            return Ok(None);
        };
        std::fs::write(&dest, &*bytes).map_err(|e| format!("保存图片失败：{e}"))?;
        Ok(Some(dest.to_string_lossy().into_owned()))
    })
    .await
    .map_err(|e| format!("保存任务异常：{e}"))?
}

fn parse_query_map(uri: &http::Uri) -> HashMap<String, String> {
    let Some(q) = uri.query() else {
        return HashMap::new();
    };
    url::form_urlencoded::parse(q.as_bytes())
        .map(|(k, v)| (k.into_owned(), v.into_owned()))
        .collect()
}

fn error_response(status: u16, msg: &str) -> http::Response<Vec<u8>> {
    http::Response::builder()
        .status(status)
        .header("Content-Type", "text/plain; charset=utf-8")
        .header("Access-Control-Allow-Origin", "*")
        .body(msg.as_bytes().to_vec())
        .unwrap()
}

fn image_response(bytes: Vec<u8>, mime: &str, cache_max_age: u32) -> http::Response<Vec<u8>> {
    http::Response::builder()
        .status(200)
        .header("Content-Type", mime)
        .header("Access-Control-Allow-Origin", "*")
        .header(
            "Cache-Control",
            if cache_max_age > 0 {
                format!("public, max-age={cache_max_age}")
            } else {
                "no-cache".to_string()
            },
        )
        .body(bytes)
        .unwrap()
}

fn main() {
    tauri::Builder::default()
        .register_asynchronous_uri_scheme_protocol("ehimg", |ctx, request, responder| {
            let app = ctx.app_handle().clone();
            let uri = request.uri().clone();
            let path = uri.path().to_string();
            let params = parse_query_map(&uri);

            tauri::async_runtime::spawn(async move {
                let state = app.state::<AppState>();
                let cache = state.cache.clone();

                match path.as_str() {
                    "/thumb" => {
                        let Some(thumb_url) = params.get("url") else {
                            responder.respond(error_response(400, "missing url"));
                            return;
                        };
                        let referer = params.get("ref").map(|s| s.as_str());
                        match cache.get_thumbnail(thumb_url, referer).await {
                            Ok(img) => {
                                responder.respond(image_response(
                                    img.bytes.as_ref().clone(),
                                    &img.mime,
                                    86400,
                                ));
                            }
                            Err(err) => responder.respond(error_response(502, &err)),
                        }
                    }
                    "/page" => {
                        let Some(gurl) = params.get("url") else {
                            responder.respond(error_response(400, "missing gallery url"));
                            return;
                        };
                        let page: usize = params
                            .get("index")
                            .and_then(|s| s.parse().ok())
                            .unwrap_or(0);
                        let force_reload = params.get("reload").is_some_and(|v| v == "1");
                        let is_prefetch = params.get("prefetch").is_some_and(|v| v == "1");
                        let total: usize = params
                            .get("total")
                            .and_then(|s| s.parse().ok())
                            .unwrap_or(0);

                        if page == 0 {
                            responder.respond(error_response(400, "invalid page index"));
                            return;
                        }

                        // Kick off background lookahead prefetching for active reader pages only (never for prefetch/predecode requests)
                        if !is_prefetch && total > 0 {
                            cache.prefetch_around(gurl.clone(), page, total);
                        }

                        match cache.get_page(gurl, page, force_reload, is_prefetch).await {
                            Ok(img) => {
                                responder.respond(image_response(
                                    img.bytes.as_ref().clone(),
                                    &img.mime,
                                    if force_reload { 0 } else { 86400 },
                                ));
                            }
                            Err(err) => responder.respond(error_response(502, &err)),
                        }
                    }
                    _ => responder.respond(error_response(404, "unknown ehimg route")),
                }
            });
        })
        .setup(|app| {
            let data_dir = app.path().app_local_data_dir()?;
            let config = Arc::new(
                ConfigStore::open(&data_dir).map_err(std::io::Error::other)?,
            );
            let network = Arc::new(
                Network::new(config.clone()).map_err(std::io::Error::other)?,
            );
            let cache = Arc::new(
                ImageCacheEngine::new(&data_dir, network.clone(), config.clone())
                    .map_err(std::io::Error::other)?,
            );
            let library = Arc::new(
                Library::open(data_dir.join("library.json")).map_err(std::io::Error::other)?,
            );
            let downloads = Arc::new(
                DownloadManager::open(&data_dir).map_err(std::io::Error::other)?,
            );

            // Background cache pruning & stale updater cleanup on startup (offloaded to blocking pool)
            let cache_for_prune = cache.clone();
            let data_for_cleanup = data_dir.clone();
            tauri::async_runtime::spawn(async move {
                let _ = tokio::task::spawn_blocking(move || {
                    cache_for_prune.prune_disk_cache_if_needed();
                    updater::cleanup_stale_updates(&data_for_cleanup);
                })
                .await;
            });

            let initial_theme = config.get_settings().theme;
            let config_for_theme = config.clone();
            let app_handle = app.handle().clone();

            let reader_active = Arc::new(std::sync::atomic::AtomicBool::new(false));
            let reader_active_for_theme = reader_active.clone();

            app.manage(AppState {
                data_dir,
                config,
                network,
                cache,
                library,
                downloads,
                sync_server: Arc::new(SyncServerState::default()),
                reader_active,
                catalog_prefetch_gen: Arc::new(std::sync::atomic::AtomicU64::new(0)),
            });

            apply_window_theme(&app_handle, &initial_theme, false);
            if let Some(main_win) = app.get_webview_window("main") {
                let win_clone = main_win.clone();
                let handle_clone = app_handle.clone();
                main_win.on_window_event(move |event| {
                    if let WindowEvent::ThemeChanged(new_theme) = event {
                        if reader_active_for_theme.load(std::sync::atomic::Ordering::SeqCst) {
                            return;
                        }
                        if config_for_theme.get_settings().theme != "system" {
                            return;
                        }
                        let resolved = if matches!(new_theme, Theme::Dark) {
                            "dark"
                        } else {
                            "light"
                        };
                        #[cfg(target_os = "windows")]
                        win_chrome::apply(&win_clone, resolved == "dark", false);
                        let _ = handle_clone.emit("os-theme-changed", resolved);
                    }
                });
                // Safety fallback: ensure main window reveals within 600ms even if frontend delays
                let fallback_handle = app_handle.clone();
                let fallback_theme = initial_theme.clone();
                tauri::async_runtime::spawn(async move {
                    tokio::time::sleep(std::time::Duration::from_millis(600)).await;
                    if let Some(w) = fallback_handle.get_webview_window("main")
                        && !w.is_visible().unwrap_or(true) {
                            apply_window_theme(&fallback_handle, &fallback_theme, false);
                            let _ = w.show();
                            let _ = w.set_focus();
                        }
                });
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            catalog,
            catalog_jump,
            detail,
            prefetch_detail,
            prefetch_pages,
            cached_pages,
            get_session,
            open_external,
            start_browser_sync,
            stop_browser_sync,
            open_login,
            refresh_igneous,
            import_cookies,
            logout,
            get_settings,
            get_image_quota,
            reset_image_quota,
            archive_info,
            archive_download,
            check_update,
            install_update,
            cloud_favorite_options,
            cloud_favorite_update,
            apply_theme_now,
            save_settings,
            sync_reader_chrome,
            show_main_window,
            cache_stats,
            prune_cache,
            clear_cache,
            library_list,
            library_update,
            library_remove_history,
            library_clear_history,
            download_list,
            download_start,
            download_pause,
            download_delete,
            export_download_zip,
            save_reader_page,
        ])
        .run(tauri::generate_context!())
        .expect("failed to run CatViewer Desktop");
}
