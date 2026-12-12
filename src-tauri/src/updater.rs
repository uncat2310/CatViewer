use crate::net::Network;
use reqwest::header;
use serde::{Deserialize, Serialize};
use std::{
    path::{Path, PathBuf},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant},
};

static UPDATE_IN_PROGRESS: AtomicBool = AtomicBool::new(false);

struct UpdateBusyGuard;
impl Drop for UpdateBusyGuard {
    fn drop(&mut self) {
        UPDATE_IN_PROGRESS.store(false, Ordering::Release);
    }
}
use tauri::{AppHandle, Emitter};
use tokio::io::AsyncWriteExt;
use url::Url;

pub const CURRENT_VERSION: &str = env!("CARGO_PKG_VERSION");
const RELEASES_LIST_API_URL: &str =
    "https://api.github.com/repos/uncat2310/CatViewer/releases?per_page=10";
const MAX_UPDATE_BYTES: u64 = 120 * 1024 * 1024;
const MIN_UPDATE_BYTES: u64 = 1024 * 1024;

#[derive(Clone, Debug, Deserialize)]
pub struct GhAsset {
    pub name: String,
    pub browser_download_url: String,
    #[serde(default)]
    pub size: u64,
}

#[derive(Clone, Debug, Deserialize)]
pub struct GhRelease {
    pub tag_name: String,
    #[serde(default)]
    pub draft: bool,
    #[serde(default)]
    pub prerelease: bool,
    #[serde(default)]
    pub html_url: String,
    #[serde(default)]
    pub body: String,
    #[serde(default)]
    pub published_at: String,
    #[serde(default)]
    pub assets: Vec<GhAsset>,
}

#[derive(Clone, Debug, Serialize)]
pub struct UpdateInfo {
    pub current_version: String,
    pub latest_version: String,
    pub has_update: bool,
    pub asset_name: String,
    pub download_url: String,
    pub asset_size: u64,
    pub release_url: String,
    pub release_notes: String,
    pub published_at: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct UpdateProgressEvent {
    pub stage: String, // "downloading" | "verifying" | "installing" | "error"
    pub downloaded: u64,
    pub total: u64,
    pub percent: u8,
    pub message: String,
}

/// Parses "v1.7.0", "1.7.0", or "1.7.0-beta.1" into (major, minor, patch, is_prerelease).
pub fn parse_semver(raw: &str) -> Option<(u64, u64, u64, bool)> {
    let trimmed = raw.trim().trim_start_matches(['v', 'V']);
    if trimmed.is_empty() {
        return None;
    }
    let (core, is_pre) = match trimmed.split_once(['-', '+']) {
        Some((c, suffix)) => (c, trimmed.contains('-') && !suffix.is_empty()),
        None => (trimmed, false),
    };
    let mut parts = core.split('.');
    let major = parts.next()?.parse::<u64>().ok()?;
    let minor = parts.next().unwrap_or("0").parse::<u64>().ok()?;
    let patch = parts.next().unwrap_or("0").parse::<u64>().ok()?;
    Some((major, minor, patch, is_pre))
}

pub fn is_newer_version(current: &str, latest: &str) -> bool {
    let (Some(cur), Some(lat)) = (parse_semver(current), parse_semver(latest)) else {
        return false;
    };
    let cur_core = (cur.0, cur.1, cur.2);
    let lat_core = (lat.0, lat.1, lat.2);
    if lat_core != cur_core {
        return lat_core > cur_core;
    }
    // Same core version: stable release is newer than prerelease
    cur.3 && !lat.3
}

/// Strictly allows HTTPS GitHub release API & asset CDN domains only.
pub fn is_allowed_update_url(url: &Url) -> bool {
    if url.scheme() != "https" || !url.username().is_empty() || url.password().is_some() || url.port().is_some() {
        return false;
    }
    let Some(host) = url.host_str() else {
        return false;
    };
    let lower = host.to_ascii_lowercase();
    lower == "github.com"
        || lower == "api.github.com"
        || lower
            .strip_suffix("githubusercontent.com")
            .is_some_and(|prefix| prefix.ends_with('.'))
}

pub fn select_release_asset(assets: &[GhAsset]) -> Option<GhAsset> {
    let exe_assets: Vec<&GhAsset> = assets
        .iter()
        .filter(|a| {
            a.name.to_ascii_lowercase().ends_with(".exe")
                && Url::parse(&a.browser_download_url)
                    .ok()
                    .is_some_and(|u| is_allowed_update_url(&u))
        })
        .collect();

    if let Some(a) = exe_assets
        .iter()
        .find(|a| a.name.to_ascii_lowercase().contains("portable"))
    {
        return Some((*a).clone());
    }

    if let Some(a) = exe_assets
        .iter()
        .find(|a| !a.name.to_ascii_lowercase().contains("setup"))
    {
        return Some((*a).clone());
    }

    exe_assets.first().map(|a| (*a).clone())
}

/// Picks the newest stable (non-draft, non-prerelease) release with a Windows `.exe` asset.
/// Skips Android-only releases cleanly; falls back to the newest stable release with `None` asset
/// so callers never falsely report an installable update.
pub fn select_desktop_release(releases: &[GhRelease]) -> Option<(&GhRelease, Option<GhAsset>)> {
    let stable: Vec<&GhRelease> = releases
        .iter()
        .filter(|r| !r.draft && !r.prerelease)
        .collect();

    let mut best_with_asset = None;
    for rel in &stable {
        let Some(asset) = select_release_asset(&rel.assets) else {
            continue;
        };
        let ver = parse_semver(&rel.tag_name).map(|(ma, mi, pa, pre)| (ma, mi, pa, !pre));
        let is_better = match &best_with_asset {
            None => true,
            Some((_, _, best_ver)) => ver > *best_ver,
        };
        if is_better {
            best_with_asset = Some((*rel, asset, ver));
        }
    }

    if let Some((rel, asset, _)) = best_with_asset {
        return Some((rel, Some(asset)));
    }

    stable.first().map(|rel| (*rel, None))
}

pub async fn check_latest_release(network: &Network) -> Result<UpdateInfo, String> {
    let url = Url::parse(RELEASES_LIST_API_URL).expect("static releases url");
    let resp = network
        .raw_client()
        .get(url)
        .timeout(Duration::from_secs(15))
        .header(header::ACCEPT, "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28")
        .header(
            header::USER_AGENT,
            format!("CatViewer-Desktop/{CURRENT_VERSION}"),
        )
        .send()
        .await
        .map_err(|e| {
            if e.is_timeout() {
                "连接 GitHub 检查更新超时，请检查代理或网络。".to_string()
            } else {
                format!("无法连接 GitHub 检查更新：{e}")
            }
        })?;

    if !resp.status().is_success() {
        return Err(format!(
            "GitHub 更新服务返回状态 {}，请稍后再试。",
            resp.status().as_u16()
        ));
    }

    let releases: Vec<GhRelease> = resp
        .json()
        .await
        .map_err(|e| format!("解析更新信息失败：{e}"))?;

    let Some((release, chosen)) = select_desktop_release(&releases) else {
        return Ok(UpdateInfo {
            current_version: CURRENT_VERSION.to_string(),
            latest_version: CURRENT_VERSION.to_string(),
            has_update: false,
            asset_name: String::new(),
            download_url: String::new(),
            asset_size: 0,
            release_url: "https://github.com/uncat2310/CatViewer/releases".into(),
            release_notes: String::new(),
            published_at: String::new(),
        });
    };

    let latest_clean = release
        .tag_name
        .trim()
        .trim_start_matches(['v', 'V'])
        .to_string();
    let has_update = chosen.is_some() && is_newer_version(CURRENT_VERSION, &latest_clean);

    let (asset_name, download_url, asset_size) = match chosen {
        Some(a) => (a.name, a.browser_download_url, a.size),
        None => (String::new(), String::new(), 0),
    };

    let release_url = Url::parse(&release.html_url)
        .ok()
        .filter(is_allowed_update_url)
        .map(|u| u.to_string())
        .unwrap_or_else(|| "https://github.com/uncat2310/CatViewer/releases/latest".into());

    Ok(UpdateInfo {
        current_version: CURRENT_VERSION.to_string(),
        latest_version: latest_clean,
        has_update,
        asset_name,
        download_url,
        asset_size,
        release_url,
        release_notes: release.body.trim().to_string(),
        published_at: release.published_at.clone(),
    })
}

pub fn cleanup_stale_updates(data_dir: &Path) {
    let dir = data_dir.join("updates");
    let Ok(entries) = std::fs::read_dir(&dir) else {
        return;
    };
    let now = std::time::SystemTime::now();
    for entry in entries.flatten() {
        let path = entry.path();
        let stale = entry
            .metadata()
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| now.duration_since(t).ok())
            .is_some_and(|age| age > Duration::from_secs(600));
        if stale {
            let _ = std::fs::remove_file(&path);
        }
    }
}

fn emit_progress(
    app: &AppHandle,
    stage: &str,
    downloaded: u64,
    total: u64,
    percent: u8,
    message: impl Into<String>,
) {
    let _ = app.emit(
        "update-progress",
        UpdateProgressEvent {
            stage: stage.to_string(),
            downloaded,
            total,
            percent,
            message: message.into(),
        },
    );
}

pub async fn download_and_install(
    app: AppHandle,
    network: Arc<Network>,
    data_dir: PathBuf,
    download_url: String,
    version: String,
    expected_size: u64,
) -> Result<(), String> {
    if UPDATE_IN_PROGRESS
        .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
        .is_err()
    {
        return Err("更新任务正在进行中，请稍候。".into());
    }
    let _guard = UpdateBusyGuard;

    let mut current_url = Url::parse(&download_url)
        .ok()
        .filter(is_allowed_update_url)
        .ok_or("无效或不受信任的更新下载地址。")?;

    emit_progress(&app, "downloading", 0, expected_size, 0, "正在连接下载服务器…");

    // Follow GitHub release CDN redirects manually while strictly validating every hop
    let mut response = None;
    for _ in 0..7 {
        let resp = network
            .raw_client()
            .get(current_url.clone())
            .timeout(Duration::from_secs(180))
            .header(
                header::USER_AGENT,
                format!("CatViewer-Desktop/{CURRENT_VERSION}"),
            )
            .send()
            .await
            .map_err(|e| format!("下载更新连接失败：{e}"))?;

        if resp.status().is_redirection() {
            let loc = resp
                .headers()
                .get(header::LOCATION)
                .and_then(|v| v.to_str().ok())
                .ok_or("更新重定向缺少目标地址。")?;
            let next_url = current_url
                .join(loc)
                .map_err(|_| "更新重定向地址无效。")?;
            if !is_allowed_update_url(&next_url) {
                return Err("已拦截不受信任的更新重定向域名。".into());
            }
            current_url = next_url;
            continue;
        }

        if !resp.status().is_success() {
            return Err(format!("下载更新失败（HTTP {}）。", resp.status().as_u16()));
        }
        response = Some(resp);
        break;
    }

    let mut resp = response.ok_or("更新下载重定向次数过多。")?;
    let total = resp.content_length().unwrap_or(expected_size);
    if total > MAX_UPDATE_BYTES {
        return Err("更新包体积异常超出安全上限。".into());
    }

    let updates_dir = data_dir.join("updates");
    tokio::fs::create_dir_all(&updates_dir)
        .await
        .map_err(|e| format!("无法创建更新目录：{e}"))?;

    let safe_ver: String = version
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
        .collect();
    let tag = if safe_ver.is_empty() {
        "latest".to_string()
    } else {
        safe_ver
    };
    let part_path = updates_dir.join(format!("CatViewer-Update-{tag}.exe.part"));
    let final_path = updates_dir.join(format!("CatViewer-Update-{tag}.exe"));
    let _ = tokio::fs::remove_file(&part_path).await;
    let _ = tokio::fs::remove_file(&final_path).await;

    let mut file = tokio::fs::File::create(&part_path)
        .await
        .map_err(|e| format!("无法创建临时更新文件：{e}"))?;

    let mut downloaded: u64 = 0;
    let mut header_bytes = [0u8; 2];
    let mut header_filled = 0usize;
    let mut last_emit = Instant::now();
    let mut last_pct: u8 = 0;

    while let Some(chunk) = resp
        .chunk()
        .await
        .map_err(|e| format!("下载更新包中断：{e}"))?
    {
        if header_filled < 2 {
            let take = (2 - header_filled).min(chunk.len());
            header_bytes[header_filled..header_filled + take].copy_from_slice(&chunk[..take]);
            header_filled += take;
        }
        downloaded = downloaded.saturating_add(chunk.len() as u64);
        if downloaded > MAX_UPDATE_BYTES {
            let _ = tokio::fs::remove_file(&part_path).await;
            return Err("更新包体积异常超出安全上限。".into());
        }
        file.write_all(&chunk)
            .await
            .map_err(|e| format!("写入更新包失败：{e}"))?;

        let pct = downloaded
            .saturating_mul(100)
            .checked_div(total)
            .map_or(0, |v| v.min(100) as u8);
        if pct >= last_pct.saturating_add(2) || last_emit.elapsed() >= Duration::from_millis(140) {
            last_pct = pct;
            last_emit = Instant::now();
            emit_progress(&app, "downloading", downloaded, total, pct, "正在下载新版程序…");
        }
    }

    file.flush()
        .await
        .map_err(|e| format!("刷新更新文件失败：{e}"))?;
    drop(file);

    emit_progress(&app, "verifying", downloaded, total.max(downloaded), 100, "正在校验安装包完整性…");

    if downloaded < MIN_UPDATE_BYTES || &header_bytes != b"MZ" {
        let _ = tokio::fs::remove_file(&part_path).await;
        return Err("下载的文件不是有效的 Windows 可执行程序，已取消安装。".into());
    }
    if expected_size > 0 && downloaded != expected_size {
        let _ = tokio::fs::remove_file(&part_path).await;
        return Err("更新包下载不完整，请重试。".into());
    }

    tokio::fs::rename(&part_path, &final_path)
        .await
        .map_err(|e| format!("准备更新文件失败：{e}"))?;

    emit_progress(
        &app,
        "installing",
        downloaded,
        total.max(downloaded),
        100,
        "校验完成，即将自动安装并重启…",
    );

    spawn_windows_updater(&updates_dir, &final_path)?;

    // Exit cleanly right after returning Ok(()) so the detached updater can replace the EXE without file lock.
    // Keep UPDATE_IN_PROGRESS latched until exit so rapid clicks during the 280ms window cannot spawn a second updater.
    let app_for_exit = app.clone();
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_millis(280)).await;
        app_for_exit.exit(0);
    });

    std::mem::forget(_guard);
    Ok(())
}

#[cfg(target_os = "windows")]
fn ps_single_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "''"))
}

#[cfg(target_os = "windows")]
fn spawn_windows_updater(updates_dir: &Path, downloaded_exe: &Path) -> Result<(), String> {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    let current_exe =
        std::env::current_exe().map_err(|e| format!("无法定位当前程序路径：{e}"))?;
    let pid = std::process::id();
    let script_path = updates_dir.join(format!("apply-update-{pid}.ps1"));

    let target_q = ps_single_quote(&current_exe.to_string_lossy());
    let src_q = ps_single_quote(&downloaded_exe.to_string_lossy());
    let script_q = ps_single_quote(&script_path.to_string_lossy());

    let script = format!(
        r#"$ErrorActionPreference = 'Stop'
$pidToWait = {pid}
$src = {src_q}
$target = {target_q}
$backup = $target + '.old'
$selfScript = {script_q}
try {{ Wait-Process -Id $pidToWait -Timeout 25 -ErrorAction SilentlyContinue }} catch {{}}
Start-Sleep -Milliseconds 300
$swapped = $false
for ($i = 0; $i -lt 30; $i++) {{
  try {{
    if (Test-Path -LiteralPath $backup) {{ Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue }}
    Move-Item -LiteralPath $target -Destination $backup -Force
    try {{
      Move-Item -LiteralPath $src -Destination $target -Force
      $swapped = $true
      break
    }} catch {{
      Move-Item -LiteralPath $backup -Destination $target -Force -ErrorAction SilentlyContinue
      throw
    }}
  }} catch {{
    Start-Sleep -Milliseconds 300
  }}
}}
if ($swapped) {{
  Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
}}
Start-Process -FilePath $target
Remove-Item -LiteralPath $selfScript -Force -ErrorAction SilentlyContinue
"#
    );

    // Write UTF-8 with BOM so Windows PowerShell 5.1 parses Unicode paths (e.g. Chinese folder names) accurately!
    let mut with_bom = Vec::with_capacity(3 + script.len());
    with_bom.extend_from_slice(&[0xEF, 0xBB, 0xBF]);
    with_bom.extend_from_slice(script.as_bytes());
    std::fs::write(&script_path, with_bom).map_err(|e| format!("无法写入更新脚本：{e}"))?;

    std::process::Command::new("powershell.exe")
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
        ])
        .arg(&script_path)
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
        .map_err(|e| format!("启动自动更新进程失败：{e}"))?;

    Ok(())
}

#[cfg(not(target_os = "windows"))]
fn spawn_windows_updater(_updates_dir: &Path, _downloaded_exe: &Path) -> Result<(), String> {
    Err("自动安装更新目前仅支持 Windows 平台。".into())
}
