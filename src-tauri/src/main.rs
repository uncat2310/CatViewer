#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod auth;
mod cache;
mod config;
mod export;
mod gallery;
mod history_sync;
mod library;
mod local;
mod net;
#[cfg(test)]
mod tests;
mod updater;
#[cfg(windows)]
mod wic;

use auth::{BrowserSyncInfo, SyncServerState};
use cache::{CacheStats, ImageCacheEngine};
use config::{AppSettings, AtomicBusyGuard, ConfigStore, SessionSummary};
use export::ExportResult;
use gallery::{
    ArchiveInfo, Catalog, CloudFavOptions, CloudFavUpdateResult, Detail, Gallery, ImageQuotaInfo,
    PRIVATE, PUBLIC, gallery_url, parse_gallery_id_token, site_url,
};
use library::{DownloadItem, DownloadManager, Entry, Library};
use net::{ExProbeResult, Network};
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, atomic::AtomicBool},
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, Manager, State, Theme, WindowEvent};
use updater::UpdateInfo;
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
    const DWMWA_SYSTEMBACKDROP_TYPE: u32 = 38;
    const DWMSBT_MAINWINDOW: u32 = 2;

    // Let DWM choose the user's Mica material. Unsupported versions keep the opaque WebView.
    pub fn enable_mica(window: &tauri::WebviewWindow) -> bool {
        let Ok(hwnd) = window.hwnd() else {
            return false;
        };
        unsafe {
            DwmSetWindowAttribute(
                hwnd.0,
                DWMWA_SYSTEMBACKDROP_TYPE,
                (&DWMSBT_MAINWINDOW as *const u32).cast(),
                std::mem::size_of::<u32>() as u32,
            ) >= 0
        }
    }

    pub fn apply(window: &tauri::WebviewWindow, dark: bool) {
        let Ok(hwnd) = window.hwnd() else { return };
        let raw_hwnd = hwnd.0;
        let dark_flag: u32 = if dark { 1 } else { 0 };
        let corner_pref: u32 = DWMWCP_ROUND;
        // Win32 COLORREF is 0x00BBGGRR:
        let caption_color: u32 = if dark { 0x0016_1210 } else { 0x00F8_F5F4 };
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

fn apply_window_theme(app: &AppHandle, theme_pref: &str) -> (bool, bool) {
    let Some(win) = app.get_webview_window("main") else {
        return (false, false);
    };
    let tauri_theme = match theme_pref {
        "light" => Some(Theme::Light),
        "dark" => Some(Theme::Dark),
        _ => None,
    };
    let _ = win.set_theme(tauri_theme);
    let is_dark = match tauri_theme {
        Some(Theme::Dark) => true,
        Some(Theme::Light) => false,
        None => matches!(win.theme().unwrap_or(Theme::Dark), Theme::Dark),
        _ => true,
    };
    #[cfg(target_os = "windows")]
    win_chrome::apply(&win, is_dark);
    let bg = if is_dark {
        tauri::window::Color(16, 18, 22, 255)
    } else {
        tauri::window::Color(246, 245, 242, 255)
    };
    #[cfg(target_os = "windows")]
    let mica = win_chrome::enable_mica(&win);
    #[cfg(not(target_os = "windows"))]
    let mica = false;
    let bg = if mica {
        tauri::window::Color(0, 0, 0, 0)
    } else {
        bg
    };
    let applied = win.set_background_color(Some(bg)).is_ok();
    if theme_pref == "system" {
        let _ = app.emit("os-theme-changed", if is_dark { "dark" } else { "light" });
    }
    (is_dark, applied && mica)
}

struct AppState {
    data_dir: PathBuf,
    config: Arc<ConfigStore>,
    network: Arc<Network>,
    cache: Arc<ImageCacheEngine>,
    library: Arc<Library>,
    downloads: Arc<DownloadManager>,
    sync_server: Arc<SyncServerState>,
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
    if let Some(period @ ("11" | "12" | "13" | "15")) = feed.and_then(|f| f.strip_prefix("top:")) {
        let mut url = Url::parse(&format!("https://{PUBLIC}/toplist.php")).expect("static url");
        url.query_pairs_mut().append_pair("tl", period);
        return url;
    }
    let path = match feed.unwrap_or("front") {
        "popular" => "/popular",
        "watched" => "/watched",
        "favorites" | "favorites:posted" => "/favorites.php",
        _ => "/",
    };
    let mut u = Url::parse(&format!("https://{host}{path}")).expect("static url");
    if path == "/favorites.php" {
        if let Some(slot) = favcat.filter(|&s| s <= 9) {
            u.query_pairs_mut().append_pair("favcat", &slot.to_string());
        }
        let sort = if feed == Some("favorites:posted") {
            "fs_p"
        } else {
            "fs_f"
        };
        u.query_pairs_mut().append_pair("inline_set", sort);
    } else if let Some(mask) = cats.filter(|&m| m > 0)
        && (path == "/" || path == "/watched")
    {
        u.query_pairs_mut().append_pair("f_cats", &mask.to_string());
    }
    if !query.trim().is_empty() {
        u.query_pairs_mut().append_pair("f_search", query.trim());
    }
    u
}

async fn fetch_and_parse_catalog(
    network: &Arc<Network>,
    cache: &Arc<ImageCacheEngine>,
    base: Url,
    bypass: bool,
) -> Result<Catalog, String> {
    let cache_key = cache.metadata_key(base.as_str());
    // Recheck account filters on first opening the home feed after a restart.
    let check_profile =
        !bypass && base.path() == "/" && base.query().is_none() && network.session().is_logged_in();
    if !bypass {
        let cached = if check_profile {
            cache.memory_catalog(&cache_key)
        } else {
            cache.get_cached_catalog(&cache_key).await
        };
        if let Some(hit) = cached {
            return Ok(hit);
        }
    }
    let (cell, _inflight_guard) = cache.acquire_catalog_cell(&cache_key, bypass);
    let net = network.clone();
    let cache_c = cache.clone();
    let key_c = cache_key;
    cell.get_or_init(|| async move {
        let document = match net.html(base.clone()).await {
            Ok(document) => document,
            Err(err) if check_profile => {
                return cache_c.get_cached_catalog(&key_c).await.ok_or(err);
            }
            Err(err) => return Err(err),
        };
        let cat = tokio::task::spawn_blocking(move || gallery::parse_catalog(&base, &document))
            .await
            .map_err(|e| format!("解析画廊列表异常：{e}"))??;
        cache_c.put_cached_catalog(key_c, cat.clone());
        Ok(cat)
    })
    .await
    .clone()
}

async fn fetch_catalog_url(
    state: &AppState,
    base: Url,
    bypass: bool,
    prewarm_covers: bool,
) -> Result<Catalog, String> {
    let parsed = fetch_and_parse_catalog(&state.network, &state.cache, base, bypass).await?;
    if prewarm_covers {
        state.cache.prewarm_covers(&parsed, usize::MAX);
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
            let Ok(parsed_next) = fetch_and_parse_catalog(&network, &cache, next_url, false).await
            else {
                return;
            };
            if prefetch_gen.load(std::sync::atomic::Ordering::SeqCst) != prefetch_seq {
                return;
            }
            cache.prewarm_covers(&parsed_next, 16);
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
        && site_url(&parsed)
        && parsed.host_str() == Some(host)
    {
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
        let mut current_cat = fetch_catalog_url(&state, current_url, false, false).await?;

        let going_forward = target > cur_page;
        for _ in 0..diff {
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
            current_cat = fetch_catalog_url(&state, next_url, false, false).await?;
        }
        // Prewarm the landing page exactly once, even if the site has no further cursor.
        state.cache.prewarm_covers(&current_cat, usize::MAX);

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
    range_url
        .query_pairs_mut()
        .append_pair("range", &pct.to_string());
    let cat = fetch_catalog_url(&state, range_url.clone(), false, true).await?;
    Ok(CatalogJumpResult {
        actual_page: target.min(total_est),
        approximate: true,
        discovered: vec![(target.min(total_est), range_url.to_string())],
        catalog: cat,
    })
}

async fn cached_detail(
    state: &AppState,
    url: &str,
    overview_page: usize,
    force_refresh: bool,
) -> Result<Detail, String> {
    let base = checked_gallery(url)?;
    let mut fetch_url = base.clone();
    if overview_page > 0 {
        fetch_url
            .query_pairs_mut()
            .append_pair("p", &overview_page.to_string());
    }
    let cache_key = state.cache.metadata_key(fetch_url.as_str());

    let parsed = if !force_refresh
        && let Some(hit) = state.cache.get_cached_detail(&cache_key).await
    {
        hit
    } else {
        let (cell, _inflight_guard) = state.cache.acquire_detail_cell(&cache_key, force_refresh);
        let net = state.network.clone();
        let cache = state.cache.clone();
        let base_c = base.clone();
        let fetch_c = fetch_url.clone();
        let key_c = cache_key.clone();
        cell.get_or_init(|| async move {
            let document = net.html(fetch_c).await?;
            let d = tokio::task::spawn_blocking(move || {
                gallery::parse_detail(&base_c, &document, overview_page)
            })
            .await
            .map_err(|e| format!("解析画廊详情异常：{e}"))??;
            cache.seed_detail(&d).await;
            cache.put_cached_detail(key_c, d.clone());
            Ok(d)
        })
        .await
        .clone()?
    };

    Ok(parsed)
}

async fn load_detail_inner(
    state: &AppState,
    url: &str,
    overview_page: usize,
    force_refresh: bool,
    prewarm_pages: bool,
) -> Result<Detail, String> {
    let parsed = cached_detail(state, url, overview_page, force_refresh).await?;
    if prewarm_pages && overview_page == 0 && parsed.total > 0 {
        let resume_page = state
            .library
            .get(&parsed.gallery.url)
            .map(|e| e.page)
            .filter(|&pg| pg >= 1 && pg <= parsed.total)
            .unwrap_or(1);
        state
            .cache
            .prewarm_gallery(parsed.gallery.url.clone(), resume_page, parsed.total);
    }

    let previews = parsed
        .previews
        .values()
        .filter_map(|p| p.thumb_url.as_deref());
    state.cache.prewarm_thumbs(
        parsed.gallery.cover.as_deref().into_iter().chain(previews),
        &parsed.gallery.url,
    );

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
    rapid: bool,
) -> Result<(), String> {
    let base = checked_gallery(&url)?;
    state.cache.prefetch_around(base.into(), page, total, rapid);
    Ok(())
}

#[tauri::command]
async fn cached_pages(
    state: State<'_, AppState>,
    url: String,
    total: usize,
) -> Result<Vec<usize>, String> {
    let base = checked_gallery(&url)?;
    let (gid, _) = parse_gallery_id_token(&base).ok_or("无效的画廊地址")?;
    let cache = state.cache.clone();
    tokio::task::spawn_blocking(move || cache.cached_pages_list(gid, total))
        .await
        .map_err(|e| format!("查询缓存页数异常：{e}"))
}

#[tauri::command]
async fn account_tag_palette(
    state: State<'_, AppState>,
) -> Result<std::collections::BTreeMap<String, u32>, String> {
    if !state.config.get_session().is_logged_in() {
        return Ok(Default::default());
    }
    let html = state
        .network
        .html(Url::parse("https://e-hentai.org/mytags").unwrap())
        .await?;
    tokio::task::spawn_blocking(move || gallery::account_palette(&html))
        .await
        .map_err(|e| e.to_string())?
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
fn preview_cookie_input(raw: String) -> Result<String, String> {
    let session = auth::parse_cookie_input(&raw)?;
    let mut labels = vec!["已识别账号和登录密钥"];
    if session.has_valid_igneous() {
        labels.push("里站权限");
    }
    if !session.sk.is_empty() {
        labels.push("站点设置");
    }
    Ok(labels.join(" · "))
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

fn require_logged_in(config: &ConfigStore, action_msg: &str) -> Result<(), String> {
    if !config.get_session().is_logged_in() {
        return Err(action_msg.into());
    }
    Ok(())
}

fn gallery_fav_popup_url(config: &ConfigStore, url: &str) -> Result<(Url, Url), String> {
    require_logged_in(
        config,
        "云端收藏需要先登录 E-Hentai 账号，请前往「账号与设置」登录。",
    )?;
    let canonical = checked_gallery(url)?;
    let (gid, token) = parse_gallery_id_token(&canonical).ok_or("无效的画廊地址。")?;
    let host = canonical.host_str().unwrap_or(PUBLIC);
    let popup_url = Url::parse(&format!(
        "https://{host}/gallerypopups.php?gid={gid}&t={token}&act=addfav"
    ))
    .map_err(|_| "无效的云端收藏请求地址。")?;
    Ok((canonical, popup_url))
}

#[tauri::command]
async fn rename_cloud_folder(
    state: State<'_, AppState>,
    slot: u8,
    name: String,
) -> Result<(), String> {
    require_logged_in(&state.config, "请先登录。")?;
    let member = state.config.get_session().ipb_member_id;
    let url = Url::parse("https://e-hentai.org/uconfig.php").expect("settings URL");
    let name = name.trim();
    let html = state.network.html(url.clone()).await?;
    let fields = gallery::folder_fields(&html, slot, name)?;
    let form: Vec<_> = fields
        .iter()
        .map(|(k, v)| (k.as_str(), v.as_str()))
        .collect();
    if state.config.get_session().ipb_member_id != member {
        return Err("账号已变化，请重新打开。".into());
    }
    state
        .network
        .post_form(url.clone(), &form, Some(&url), "收藏夹改名")
        .await?;
    let check = state.network.html(url).await?;
    if !gallery::folder_saved(&check, slot, name) {
        return Err("未能确认改名，请刷新云端收藏核对。".into());
    }
    state
        .catalog_prefetch_gen
        .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    state.cache.invalidate_folder_lists();
    Ok(())
}

#[tauri::command]
async fn post_gallery_comment(
    state: State<'_, AppState>,
    url: String,
    text: String,
) -> Result<(), String> {
    require_logged_in(&state.config, "请先登录。")?;
    let member = state.config.get_session().ipb_member_id;
    let mut page = checked_gallery(&url)?;
    page.query_pairs_mut().append_pair("hc", "1");
    let text = text.trim();
    if text.is_empty() {
        return Err("请输入评论。".into());
    }
    let before = state.network.html(page.clone()).await?;
    let (allowed, old) = gallery::comment_bodies(&before);
    if !allowed || member != state.config.get_session().ipb_member_id {
        return Err("当前页面不允许评论，请检查登录状态。".into());
    }
    let result = state
        .network
        .post_form(
            page.clone(),
            &[("commenttext_new", text)],
            Some(&page),
            "发表评论",
        )
        .await?;
    let query = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let confirmed = |html: &str| {
        gallery::comment_bodies(html)
            .1
            .into_iter()
            .any(|s| !old.contains(&s) && s.contains(&query))
    };
    if !confirmed(&result) && !confirmed(&state.network.html(page).await?) {
        return Err("未能确认发表，请刷新评论核对，避免重复提交。".into());
    }
    Ok(())
}

#[tauri::command]
async fn cloud_favorite_options(
    state: State<'_, AppState>,
    url: String,
) -> Result<CloudFavOptions, String> {
    let (_, popup_url) = gallery_fav_popup_url(&state.config, &url)?;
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
    let (canonical, popup_url) = gallery_fav_popup_url(&state.config, &url)?;

    let clean_note: String = note.unwrap_or_default().trim().chars().take(200).collect();

    let next_slot = favcat.map(|slot| slot.min(9));
    let category = next_slot.map_or_else(|| "favdel".to_owned(), |slot| slot.to_string());
    let (apply, sent_note) = if next_slot.is_some() {
        ("Add to Favorites", clean_note.as_str())
    } else {
        ("Apply Changes", "")
    };
    // A successful write may return an unrelated form. Only the fresh popup represents state.
    state
        .network
        .post_form(
            popup_url.clone(),
            &[
                ("favcat", &category),
                ("favnote", sent_note),
                ("apply", apply),
                ("update", "1"),
            ],
            Some(&popup_url),
            "云端收藏",
        )
        .await?;

    state
        .catalog_prefetch_gen
        .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    state
        .cache
        .invalidate_cloud_favorite_caches(canonical.as_str());

    let readback = state.network.html(popup_url).await;
    gallery::verify_favorite(readback.as_deref().ok(), next_slot, sent_note)?;
    let next_name = next_slot.map_or_else(String::new, |slot| {
        slot_name
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| format!("Favorites {slot}"))
    });

    Ok(CloudFavUpdateResult {
        cloud_fav_slot: next_slot,
        cloud_fav_name: next_name,
    })
}

static ARCHIVE_DOWNLOAD_BUSY: AtomicBool = AtomicBool::new(false);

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

fn emit_archive_progress(
    app: &AppHandle,
    stage: &str,
    downloaded: u64,
    total: u64,
    percent: u8,
    message: &str,
) {
    let _ = app.emit(
        "archive-progress",
        ArchiveProgressEvent {
            stage: stage.into(),
            downloaded,
            total,
            percent,
            message: message.into(),
        },
    );
}

#[tauri::command]
async fn get_image_quota(state: State<'_, AppState>) -> Result<ImageQuotaInfo, String> {
    require_logged_in(&state.config, "查看实时图片配额需要先登录 E-Hentai 账号。")?;
    let home_url = Url::parse("https://e-hentai.org/home.php").expect("static home url");
    let html = state.network.html(home_url).await?;
    gallery::parse_image_limits(&html)
}

#[tauri::command]
async fn reset_image_quota(state: State<'_, AppState>) -> Result<ImageQuotaInfo, String> {
    require_logged_in(&state.config, "重置图片配额需要先登录 E-Hentai 账号。")?;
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
    require_logged_in(&state.config, "官方归档原包下载需要先登录 E-Hentai 账号。")?;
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
    require_logged_in(&state.config, "官方归档原包下载需要先登录 E-Hentai 账号。")?;
    let arch_url = Url::parse(&archiver_url)
        .ok()
        .filter(|u| site_url(u) && u.path().ends_with("/archiver.php"))
        .ok_or("无效的官方归档请求地址。")?;
    let clean_type = match dltype.as_str() {
        "org" => "org",
        "res" => "res",
        _ => return Err("不支持的归档类型。".into()),
    };

    let Some(_busy_guard) = AtomicBusyGuard::try_acquire(&ARCHIVE_DOWNLOAD_BUSY) else {
        return Err("已有官方归档下载正在进行中，请等待完成。".into());
    };

    // Pick save path BEFORE spending GP/Credits so cancelling costs 0!
    let suffix = if clean_type == "org" {
        "Original"
    } else {
        "Resample"
    };
    let safe_name = format!(
        "{} [{}] ({suffix}).zip",
        export::sanitize_filename(&title),
        gid
    );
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

    emit_archive_progress(
        &app,
        "requesting",
        0,
        0,
        0,
        "正在向 E-Hentai 申请官方归档链接…",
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
                emit_archive_progress(
                    &app_for_cb,
                    "downloading",
                    downloaded,
                    total,
                    pct,
                    "正在高速下载官方归档压缩包…",
                );
            }
        })
        .await?;

    let _ = tokio::fs::remove_file(&dest_path).await;
    tokio::fs::rename(&part_path, &dest_path)
        .await
        .map_err(|e| format!("保存归档文件失败：{e}"))?;

    emit_archive_progress(&app, "done", bytes, bytes, 100, "官方归档下载完成！");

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
    let (is_dark, _) = apply_window_theme(&app, &theme);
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
        let _ = apply_window_theme(&app, &saved.theme);
    }
    if saved.concurrency != old.concurrency
        || saved.image_quality != old.image_quality
        || saved.preload_count != old.preload_count
    {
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
    tokio::task::spawn_blocking(move || cache.prune_disk_cache_if_needed())
        .await
        .map_err(|e| format!("清理缓存任务异常：{e}"))
}

#[tauri::command]
fn show_main_window(app: AppHandle, state: State<'_, AppState>) -> bool {
    let theme_pref = state.config.get_settings().theme;
    let (_, mica) = apply_window_theme(&app, &theme_pref);
    if let Some(win) = app.get_webview_window("main") {
        let _ = win.show();
        let _ = win.set_focus();
    }
    mica
}

#[tauri::command]
async fn cache_stats(state: State<'_, AppState>) -> Result<CacheStats, String> {
    let cache = state.cache.clone();
    tokio::task::spawn_blocking(move || cache.stats())
        .await
        .map_err(|e| format!("读取缓存统计异常：{e}"))
}

#[tauri::command]
async fn clear_cache(state: State<'_, AppState>) -> Result<CacheStats, String> {
    let cache = state.cache.clone();
    tokio::task::spawn_blocking(move || {
        cache.clear_cache()?;
        Ok(cache.stats())
    })
    .await
    .map_err(|e| format!("清空缓存任务异常：{e}"))?
}

// Old WebDAV entries have only progress. Resolve a visible card without preloading any reader pages.
#[tauri::command]
async fn repair_history(state: State<'_, AppState>, url: String) -> Result<Option<Entry>, String> {
    let Some(mut entry) = state.library.get(&url).filter(|e| e.page > 0) else {
        return Ok(None);
    };
    if entry
        .gallery
        .cover
        .as_deref()
        .is_some_and(|s| !s.is_empty())
        && !entry.gallery.category.is_empty()
    {
        return Ok(Some(entry));
    }
    let detail = cached_detail(&state, &url, 0, false).await?;
    if detail.gallery.url != url {
        return Ok(None);
    }
    entry.gallery = detail.gallery;
    entry.total = entry.gallery.pages;
    entry.gallery.tags = detail
        .tag_groups
        .iter()
        .flat_map(|group| {
            group
                .tags
                .iter()
                .map(|tag| format!("{}:{}", group.namespace, tag))
        })
        .collect();
    let before = std::slice::from_ref(&entry);
    let records = history_sync::local(before);
    state.library.apply_sync(records.into_values(), before, 0)?;
    Ok(state.library.get(&url).filter(|e| e.page > 0))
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
fn library_remove_history(
    state: State<'_, AppState>,
    url: String,
) -> Result<Option<Entry>, String> {
    history_sync::deleting(&state.data_dir, &url, || state.library.remove_history(&url))
}

#[tauri::command]
fn library_clear_history(state: State<'_, AppState>) -> Result<Vec<Entry>, String> {
    history_sync::deleting(&state.data_dir, "*", || state.library.clear_history())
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
async fn download_delete(
    app: AppHandle,
    state: State<'_, AppState>,
    gid: u64,
) -> Result<(), String> {
    state.downloads.delete(&app, gid).await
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

    let safe_name = format!(
        "{} [{}].zip",
        export::sanitize_filename(&item.gallery.title),
        gid
    );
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
        let res =
            export::export_downloaded_gallery_zip(&downloads_dir, gid, total, &title, &url, &dest)?;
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
            if path == "/local" && ctx.webview_label() != "main" {
                responder.respond(error_response(403, "forbidden"));
                return;
            }

            tauri::async_runtime::spawn(async move {
                let state = app.state::<AppState>();
                let cache = state.cache.clone();

                match path.as_str() {
                    "/local" => {
                        let files = app.state::<local::LocalFiles>();
                        let Ok(_permit) = files.permits.acquire().await else {
                            responder.respond(error_response(503, "busy"));
                            return;
                        };
                        let handle = app.clone();
                        let result = tokio::task::spawn_blocking(move || {
                            let id = params.get("id").ok_or("missing book")?;
                            let page = params
                                .get("index")
                                .and_then(|s| s.parse().ok())
                                .unwrap_or(0);
                            handle.state::<local::LocalFiles>().page(
                                id,
                                page,
                                params.contains_key("preview"),
                            )
                        })
                        .await;
                        match result {
                            Ok(Ok((bytes, mime))) => responder.respond(
                                http::Response::builder()
                                    .header("Content-Type", mime)
                                    .header("Cache-Control", "no-store")
                                    .header("X-Content-Type-Options", "nosniff")
                                    .body(bytes)
                                    .unwrap(),
                            ),
                            _ => responder.respond(error_response(404, "local page unavailable")),
                        }
                    }
                    "/thumb" => {
                        let Some(thumb_url) = params.get("url") else {
                            responder.respond(error_response(400, "missing url"));
                            return;
                        };
                        let referer = params.get("ref").map(|s| s.as_str());
                        match cache.get_thumbnail(thumb_url, referer).await {
                            Ok(img) => {
                                responder.respond(image_response(
                                    Arc::unwrap_or_clone(img.bytes),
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

                        if page == 0 {
                            responder.respond(error_response(400, "invalid page index"));
                            return;
                        }

                        match cache.get_page(gurl, page, force_reload, is_prefetch).await {
                            Ok(img) => {
                                responder.respond(image_response(
                                    Arc::unwrap_or_clone(img.bytes),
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
            app.manage(local::LocalFiles::new(&data_dir));
            let config = Arc::new(ConfigStore::open(&data_dir).map_err(std::io::Error::other)?);
            let network = Arc::new(Network::new(config.clone()).map_err(std::io::Error::other)?);
            let cache = Arc::new(
                ImageCacheEngine::new(&data_dir, network.clone(), config.clone())
                    .map_err(std::io::Error::other)?,
            );
            let library = Arc::new(
                Library::open(data_dir.join("library.json")).map_err(std::io::Error::other)?,
            );
            let downloads =
                Arc::new(DownloadManager::open(&data_dir).map_err(std::io::Error::other)?);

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

            app.manage(AppState {
                data_dir,
                config,
                network,
                cache,
                library,
                downloads,
                sync_server: Arc::new(SyncServerState::default()),
                catalog_prefetch_gen: Arc::new(std::sync::atomic::AtomicU64::new(0)),
            });

            apply_window_theme(&app_handle, &initial_theme);
            if let Some(main_win) = app.get_webview_window("main") {
                // Tauri centers the requested content size but positions the outer frame.
                // The frameless resize border is asymmetric and depends on monitor DPI.
                #[cfg(target_os = "windows")]
                if let (Ok(outer), Ok(inner)) =
                    (main_win.outer_position(), main_win.inner_position())
                    && outer != inner
                {
                    let _ = main_win.set_position(tauri::PhysicalPosition::new(
                        outer.x - (inner.x - outer.x),
                        outer.y - (inner.y - outer.y),
                    ));
                }
                let win_clone = main_win.clone();
                let handle_clone = app_handle.clone();
                let closing = std::sync::atomic::AtomicBool::new(false);
                main_win.on_window_event(move |event| {
                    // WebView2 can suspend a minimized page before it handles the
                    // close event. Allow the normal progress/settings flush first.
                    if matches!(event, WindowEvent::CloseRequested { .. })
                        && !closing.swap(true, std::sync::atomic::Ordering::Relaxed)
                    {
                        let app = handle_clone.clone();
                        std::thread::spawn(move || {
                            std::thread::sleep(std::time::Duration::from_secs(5));
                            app.exit(0);
                        });
                    }
                    if let WindowEvent::DragDrop(tauri::DragDropEvent::Drop { paths, .. }) = event
                        && let Some(path) = paths.first()
                    {
                        handle_clone
                            .state::<local::LocalFiles>()
                            .drop_path(path.clone());
                        let _ = handle_clone.emit_to("main", "local-drop", ());
                    }
                    if let WindowEvent::ThemeChanged(new_theme) = event {
                        if config_for_theme.get_settings().theme != "system" {
                            return;
                        }
                        let resolved = if matches!(new_theme, Theme::Dark) {
                            "dark"
                        } else {
                            "light"
                        };
                        #[cfg(target_os = "windows")]
                        win_chrome::apply(&win_clone, resolved == "dark");
                        let _ = handle_clone.emit("os-theme-changed", resolved);
                    }
                });
                // Safety fallback: ensure main window reveals within 600ms even if frontend delays
                let fallback_handle = app_handle.clone();
                let fallback_theme = initial_theme.clone();
                tauri::async_runtime::spawn(async move {
                    tokio::time::sleep(std::time::Duration::from_millis(600)).await;
                    if let Some(w) = fallback_handle.get_webview_window("main")
                        && !w.is_visible().unwrap_or(true)
                    {
                        apply_window_theme(&fallback_handle, &fallback_theme);
                        let _ = w.show();
                        let _ = w.set_focus();
                    }
                });
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            local::local_open,
            local::local_recent,
            local::local_close,
            catalog,
            catalog_jump,
            detail,
            prefetch_detail,
            prefetch_pages,
            cached_pages,
            get_session,
            account_tag_palette,
            open_external,
            start_browser_sync,
            stop_browser_sync,
            open_login,
            refresh_igneous,
            preview_cookie_input,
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
            rename_cloud_folder,
            post_gallery_comment,
            cloud_favorite_update,
            apply_theme_now,
            save_settings,
            show_main_window,
            cache_stats,
            prune_cache,
            clear_cache,
            history_sync::history_profile,
            history_sync::history_auto,
            history_sync::history_sync,
            repair_history,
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
