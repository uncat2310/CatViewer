use crate::{
    config::{ConfigStore, SessionData, SessionSummary},
    net::{ExProbeResult, Network},
};
use serde::Serialize;
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::oneshot,
};
use url::Url;

const LOGIN_WINDOW_LABEL: &str = "eh-login";
const LOGIN_URL: &str = "https://forums.e-hentai.org/index.php?act=Login&CODE=00";
const DEFAULT_BROWSER_EH_URL: &str = "https://e-hentai.org/uconfig.php";
const MAX_HTTP_REQ_BYTES: usize = 64 * 1024;

#[derive(Clone, Debug, Serialize)]
pub struct BrowserSyncInfo {
    pub port: u16,
    pub token: String,
    pub eh_url: String,
    pub bookmarklet: String,
    pub console_snippet: String,
}

#[derive(Default)]
pub struct SyncServerState {
    shutdown: Mutex<Option<oneshot::Sender<()>>>,
}

impl SyncServerState {
    fn replace_shutdown(&self, tx: oneshot::Sender<()>) {
        if let Ok(mut guard) = self.shutdown.lock()
            && let Some(prev) = guard.replace(tx) {
                let _ = prev.send(());
            }
    }

    pub fn stop(&self) {
        if let Ok(mut guard) = self.shutdown.lock()
            && let Some(prev) = guard.take() {
                let _ = prev.send(());
            }
    }
}

/// Checks whether `parsed` is an allowed HTTPS external URL (E-Hentai/ExHentai or CatViewer GitHub repo).
pub fn is_allowed_external_url(parsed: &Url) -> bool {
    if parsed.scheme() != "https"
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.port().is_some()
    {
        return false;
    }
    let Some(host) = parsed.host_str() else {
        return false;
    };
    let lower = host.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "e-hentai.org" | "exhentai.org" | "forums.e-hentai.org"
    ) {
        return true;
    }
    if lower == "github.com" {
        let path = parsed.path();
        return path == "/uncat2310/CatViewer" || path.starts_with("/uncat2310/CatViewer/");
    }
    false
}

/// Restricts loopback sync CORS reflection strictly to official E-Hentai/ExHentai origins.
pub(crate) fn allowed_sync_origin(origin: Option<&str>) -> Option<&'static str> {
    match origin.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        Some("https://e-hentai.org") => Some("https://e-hentai.org"),
        Some("https://exhentai.org") => Some("https://exhentai.org"),
        Some("https://forums.e-hentai.org") => Some("https://forums.e-hentai.org"),
        _ => None,
    }
}

/// Opens a validated HTTPS URL in the user's system default browser.
pub fn open_in_default_browser(url_str: &str) -> Result<(), String> {
    let parsed = Url::parse(url_str).map_err(|_| "无效的网址")?;
    if parsed.scheme() != "https" {
        return Err("仅允许打开 HTTPS 链接".into());
    }
    if !is_allowed_external_url(&parsed) {
        return Err("仅允许打开 E-Hentai / ExHentai 或 CatViewer 官方发布页面".into());
    }

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        std::process::Command::new("rundll32")
            .args(["url.dll,FileProtocolHandler", parsed.as_str()])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .map_err(|e| format!("无法打开系统默认浏览器：{e}"))?;
        Ok(())
    }

    #[cfg(not(target_os = "windows"))]
    {
        let _ = parsed;
        Err("当前仅支持 Windows 平台打开默认浏览器".into())
    }
}

/// Reads an entire HTTP/1.x request from `stream`, looping until `\r\n\r\n` AND
/// the full `Content-Length` body have arrived (fixes Chromium split-packet POST bug).
pub(crate) async fn read_full_http_request(
    stream: &mut TcpStream,
) -> Result<(String, String, HashMap<String, String>, Vec<u8>), String> {
    let mut buf = Vec::with_capacity(4096);
    let mut chunk = [0u8; 4096];
    let mut header_end: Option<usize> = None;
    let mut content_length: usize = 0;

    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let now = tokio::time::Instant::now();
        if now >= deadline {
            break;
        }
        let n = match tokio::time::timeout(deadline - now, stream.read(&mut chunk)).await {
            Ok(Ok(0)) => break,
            Ok(Ok(n)) => n,
            Ok(Err(e)) => return Err(format!("读取失败：{e}")),
            Err(_) => break,
        };
        if buf.len() + n > MAX_HTTP_REQ_BYTES {
            return Err("请求过大".into());
        }
        buf.extend_from_slice(&chunk[..n]);

        if header_end.is_none()
            && let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                let end = pos + 4;
                header_end = Some(end);
                let header_str = String::from_utf8_lossy(&buf[..pos]);
                for line in header_str.lines().skip(1) {
                    if let Some((k, v)) = line.split_once(':')
                        && k.trim().eq_ignore_ascii_case("content-length") {
                            content_length = v.trim().parse().unwrap_or(0);
                            if content_length > MAX_HTTP_REQ_BYTES {
                                return Err("请求过大".into());
                            }
                        }
                }
            }

        if let Some(end) = header_end
            && buf.len() >= end.saturating_add(content_length) {
                break;
            }
    }

    let Some(end) = header_end else {
        return Err("无效的 HTTP 请求".into());
    };
    let header_str = String::from_utf8_lossy(&buf[..end - 4]);
    let mut lines = header_str.lines();
    let req_line = lines.next().unwrap_or_default();
    let mut parts = req_line.split_whitespace();
    let method = parts.next().unwrap_or("").to_ascii_uppercase();
    let target = parts.next().unwrap_or("").to_string();

    let mut headers = HashMap::new();
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            headers.insert(k.trim().to_ascii_lowercase(), v.trim().to_string());
        }
    }

    let body_slice = &buf[end..buf.len().min(end.saturating_add(content_length))];
    Ok((method, target, headers, body_slice.to_vec()))
}

pub(crate) fn extract_sync_token_and_cookie(
    method: &str,
    target: &str,
    headers: &HashMap<String, String>,
    body: &[u8],
) -> (String, String) {
    let mut token = String::new();
    let mut cookie = String::new();

    let mut apply_form = |bytes: &[u8]| {
        for (key, value) in url::form_urlencoded::parse(bytes) {
            match key.as_ref() {
                "token" => token = value.into_owned(),
                "cookie" | "c" => cookie = value.into_owned(),
                _ => {}
            }
        }
    };

    // Query values are defaults, fields supplied in a POST body take precedence.
    if let Some((_, query)) = target.split_once('?') {
        apply_form(query.as_bytes());
    }

    // Check POST body (supports text/plain "TOKEN\nCOOKIE", JSON, and form-urlencoded)
    if method == "POST" && !body.is_empty() {
        let ct = headers
            .get("content-type")
            .map(|s| s.to_ascii_lowercase())
            .unwrap_or_default();
        let body_str = String::from_utf8_lossy(body);

        if ct.contains("application/json") || body_str.trim_start().starts_with('{') {
            if let Ok(val) = serde_json::from_str::<serde_json::Value>(&body_str) {
                if let Some(t) = val.get("token").and_then(|v| v.as_str()) {
                    token = t.to_string();
                }
                if let Some(c) = val
                    .get("cookie")
                    .or_else(|| val.get("c"))
                    .and_then(|v| v.as_str())
                {
                    cookie = c.to_string();
                }
            }
        } else if ct.contains("text/plain") {
            if let Some((first, rest)) = body_str.split_once('\n') {
                token = first.trim().to_string();
                cookie = rest.trim().to_string();
            }
        } else {
            apply_form(body);
        }
    }

    (token, cookie)
}

/// Starts a short-lived local loopback server on 127.0.0.1:<ephemeral> to receive
/// cookies synced from the user's default browser via fetch() / bookmarklet / GET fallback.
pub async fn start_browser_sync_server(
    app: AppHandle,
    config: Arc<ConfigStore>,
    network: Arc<Network>,
    sync_state: Arc<SyncServerState>,
    open_browser: bool,
) -> Result<BrowserSyncInfo, String> {
    let listener = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("无法启动本地回环同步服务：{e}"))?;
    let port = listener
        .local_addr()
        .map_err(|e| format!("获取本地端口失败：{e}"))?
        .port();

    let token = generate_nonce();
    let (tx, mut rx) = oneshot::channel::<()>();
    sync_state.replace_shutdown(tx);

    let endpoint = format!("http://127.0.0.1:{port}/sync");
    // Top-level GET navigation avoids Chromium's Local Network Access (LNA) fetch() permission prompt
    // and avoids HTTPS->HTTP mixed-form warnings. Succeeds in one packet on all Chromium/Edge/Firefox browsers.
    let console_snippet = format!(
        "location.href='{endpoint}?token={token}&c='+encodeURIComponent(document.cookie)"
    );
    let bookmarklet = format!("javascript:void({console_snippet});");

    if open_browser {
        open_in_default_browser(DEFAULT_BROWSER_EH_URL)?;
    }

    let expected_token = token.clone();
    tauri::async_runtime::spawn(async move {
        let deadline = tokio::time::sleep(Duration::from_secs(600));
        tokio::pin!(deadline);
        let (done_tx, mut done_rx) = tokio::sync::watch::channel(false);
        let completed = Arc::new(AtomicBool::new(false));

        loop {
            tokio::select! {
                _ = &mut rx => break,
                _ = &mut deadline => break,
                changed = done_rx.changed() => {
                    if changed.is_err() || *done_rx.borrow() {
                        break;
                    }
                }
                accepted = listener.accept() => {
                    let Ok((mut stream, _)) = accepted else { continue; };
                    let expected_token = expected_token.clone();
                    let config = config.clone();
                    let network = network.clone();
                    let app = app.clone();
                    let done_tx = done_tx.clone();
                    let completed = completed.clone();

                    tokio::spawn(async move {
                        let Ok((method, target, headers, body)) = read_full_http_request(&mut stream).await else {
                            return;
                        };
                        let origin = allowed_sync_origin(headers.get("origin").map(String::as_str));

                        if method == "OPTIONS" {
                            let _ = write_cors_preflight(&mut stream, origin).await;
                            return;
                        }

                        if !target.starts_with("/sync") {
                            let _ = write_http_response(&mut stream, 404, "text/plain; charset=utf-8", origin, "Not Found").await;
                            return;
                        }

                        let is_fetch = headers.get("sec-fetch-mode").is_some_and(|v| v == "cors")
                            || headers.get("content-type").is_some_and(|v| v.contains("text/plain") || v.contains("application/json"));

                        let (req_token, raw_cookie) = extract_sync_token_and_cookie(&method, &target, &headers, &body);
                        if req_token != expected_token {
                            if is_fetch {
                                let _ = write_http_response(&mut stream, 403, "text/plain; charset=utf-8", origin, "同步令牌无效或已过期，请在 CatViewer Desktop 中重新点击「用默认浏览器同步」。").await;
                            } else {
                                let _ = write_http_response(&mut stream, 403, "text/html; charset=utf-8", origin, &sync_result_html(false, "同步令牌无效或已过期，请在 CatViewer Desktop 中重新点击「用默认浏览器同步」。")).await;
                            }
                            return;
                        }

                        match import_cookies(&config, &network, Some(raw_cookie), None, None, None).await {
                            Ok(summary) => {
                                let msg = if summary.has_igneous {
                                    "表站与里站通行证已全部同步完成！您可以返回 CatViewer Desktop 继续浏览。"
                                } else {
                                    "表站账号已同步成功！里站状态与代理提示已在 CatViewer Desktop 中显示。"
                                };
                                if is_fetch {
                                    let _ = write_http_response(&mut stream, 200, "text/plain; charset=utf-8", origin, msg).await;
                                } else {
                                    let _ = write_http_response(&mut stream, 200, "text/html; charset=utf-8", origin, &sync_result_html(true, msg)).await;
                                }
                                if !completed.swap(true, Ordering::AcqRel) {
                                    let _ = app.emit("auth-updated", &summary);
                                    if let Some(main_win) = app.get_webview_window("main") {
                                        let _ = main_win.unminimize();
                                        let _ = main_win.set_focus();
                                    }
                                    let _ = done_tx.send(true);
                                }
                            }
                            Err(err) => {
                                let msg = format!("同步失败：{err}（请确认您已在默认浏览器登录 E-Hentai 并在 e-hentai.org 页面执行同步）");
                                if is_fetch {
                                    let _ = write_http_response(&mut stream, 400, "text/plain; charset=utf-8", origin, &msg).await;
                                } else {
                                    let _ = write_http_response(&mut stream, 400, "text/html; charset=utf-8", origin, &sync_result_html(false, &msg)).await;
                                }
                            }
                        }
                    });
                }
            }
        }
    });

    Ok(BrowserSyncInfo {
        port,
        token,
        eh_url: DEFAULT_BROWSER_EH_URL.to_string(),
        bookmarklet,
        console_snippet,
    })
}

pub(crate) async fn write_cors_preflight(
    stream: &mut TcpStream,
    origin: Option<&str>,
) -> std::io::Result<()> {
    let resp = if let Some(orig) = origin {
        format!(
            "HTTP/1.1 204 No Content\r\n\
             Access-Control-Allow-Origin: {orig}\r\n\
             Vary: Origin\r\n\
             Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n\
             Access-Control-Allow-Headers: Content-Type, X-Requested-With\r\n\
             Access-Control-Allow-Private-Network: true\r\n\
             Access-Control-Max-Age: 600\r\n\
             Content-Length: 0\r\n\
             Connection: close\r\n\r\n"
        )
    } else {
        "HTTP/1.1 403 Forbidden\r\n\
         Content-Length: 0\r\n\
         Connection: close\r\n\r\n"
            .to_string()
    };
    stream.write_all(resp.as_bytes()).await?;
    stream.flush().await
}

pub(crate) async fn write_http_response(
    stream: &mut TcpStream,
    status: u16,
    content_type: &str,
    origin: Option<&str>,
    body: &str,
) -> std::io::Result<()> {
    let reason = match status {
        200 => "OK",
        400 => "Bad Request",
        403 => "Forbidden",
        _ => "Not Found",
    };
    let cors_headers = if let Some(orig) = origin {
        format!(
            "Access-Control-Allow-Origin: {orig}\r\n\
             Vary: Origin\r\n\
             Access-Control-Allow-Private-Network: true\r\n"
        )
    } else {
        String::new()
    };
    let resp = format!(
        "HTTP/1.1 {status} {reason}\r\n\
         Content-Type: {content_type}\r\n\
         {cors_headers}\
         Content-Length: {}\r\n\
         Connection: close\r\n\r\n{body}",
        body.len()
    );
    stream.write_all(resp.as_bytes()).await?;
    stream.flush().await
}

fn escape_html(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}

fn sync_result_html(ok: bool, msg: &str) -> String {
    let title = if ok {
        "已同步到 CatViewer Desktop"
    } else {
        "未能完成同步"
    };
    let safe_msg = escape_html(msg);
    let accent = if ok { "#30d158" } else { "#ff453a" };
    let icon_html = if ok { "✓" } else { "!" };
        let auto_back = if ok {
            "<script>setTimeout(()=>{try{if(history.length>1)history.back()}catch(e){}},1800)</script>"
        } else {
            ""
        };
        format!(
            r#"<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="color-scheme" content="light dark"><title>{title}</title><style>
        body{{margin:0;min-height:100vh;display:grid;place-items:center;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI Variable Text","Microsoft YaHei UI",sans-serif;background:Canvas;color:CanvasText}}
        .card{{max-width:440px;padding:32px;border-radius:18px;border:1px solid rgba(128,128,128,.22);text-align:center;box-shadow:0 18px 40px rgba(0,0,0,.12)}}
        .icon{{width:48px;height:48px;margin:0 auto 14px;border-radius:50%;display:grid;place-items:center;font-size:24px;font-weight:700;color:#fff;background:{accent}}}
        h1{{font-size:20px;margin:0 0 10px}}p{{margin:0 0 20px;font-size:14px;line-height:1.6;opacity:.82}}
        button{{border:0;border-radius:9px;padding:9px 18px;font:inherit;font-size:13.5px;font-weight:600;background:#0071e3;color:#fff;cursor:pointer}}
        </style></head><body><div class="card"><div class="icon">{icon_html}</div><h1>{title}</h1><p>{safe_msg}</p><button onclick="history.back()">返回 E-Hentai</button></div>{auto_back}</body></html>"#
        )
}

fn generate_nonce() -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let pid = std::process::id() as u128;
    let mixed = nanos ^ (pid.wrapping_mul(0x9e3779b97f4a7c15));
    format!("{:016x}{:08x}", mixed as u64, (mixed >> 64) as u32)
}

/// Opens an embedded WebView2 login window as an optional secondary fallback.
/// Uses `window.cookies()` (all cookies in the isolated login-webview) plus per-URL queries.
pub async fn open_login_window(
    app: AppHandle,
    config: Arc<ConfigStore>,
    network: Arc<Network>,
    data_dir: PathBuf,
    clear_existing: bool,
) -> Result<(), String> {
    if let Some(existing) = app.get_webview_window(LOGIN_WINDOW_LABEL) {
        let _ = existing.set_focus();
        return Ok(());
    }

    let login_data_dir = data_dir.join("login-webview");
    if clear_existing && login_data_dir.exists() {
        let _ = std::fs::remove_dir_all(&login_data_dir);
    }

    let url = Url::parse(LOGIN_URL).map_err(|_| "登录地址无效")?;
    let win = WebviewWindowBuilder::new(&app, LOGIN_WINDOW_LABEL, WebviewUrl::External(url))
        .title("登录 E-Hentai 账号 — 登录后自动获取 Cookie")
        .inner_size(960.0, 740.0)
        .center()
        .data_directory(login_data_dir)
        .build()
        .map_err(|e| format!("无法打开登录窗口：{e}"))?;

    if clear_existing {
        let _ = win.clear_all_browsing_data();
    }

    let app_clone = app.clone();
    tauri::async_runtime::spawn(async move {
        let eh_url = Url::parse("https://e-hentai.org/").unwrap();
        let forums_url = Url::parse("https://forums.e-hentai.org/").unwrap();
        let ex_url = Url::parse("https://exhentai.org/").unwrap();

        loop {
            tokio::time::sleep(Duration::from_millis(800)).await;
            let Some(window) = app_clone.get_webview_window(LOGIN_WINDOW_LABEL) else {
                break;
            };

            let mut member_id = String::new();
            let mut pass_hash = String::new();
            let mut igneous = String::new();
            let mut sk = String::new();

            let mut all_cookies = window.cookies().unwrap_or_default();
            if all_cookies.is_empty() {
                for target in [&eh_url, &forums_url, &ex_url] {
                    if let Ok(list) = window.cookies_for_url(target.clone()) {
                        all_cookies.extend(list);
                    }
                }
            }

            for c in all_cookies {
                let val = c.value().trim().trim_matches('"').to_string();
                if val.is_empty() {
                    continue;
                }
                match c.name() {
                    "ipb_member_id" if val != "0" && member_id.is_empty() => {
                        member_id = val;
                    }
                    "ipb_pass_hash" if pass_hash.is_empty() => {
                        pass_hash = val;
                    }
                    "igneous"
                        if !val.eq_ignore_ascii_case("mystery") && igneous.is_empty() =>
                    {
                        igneous = val;
                    }
                    "sk" if sk.is_empty() => {
                        sk = val;
                    }
                    _ => {}
                }
            }

            if !member_id.is_empty() && !pass_hash.is_empty() {
                let mut session = SessionData {
                    ipb_member_id: member_id,
                    ipb_pass_hash: pass_hash,
                    igneous,
                    sk,
                    ex_status: String::new(),
                    ex_message: String::new(),
                };

                if !session.has_valid_igneous() {
                    let probe = network.probe_exhentai_igneous(&session).await;
                    session.ex_status = probe.status;
                    session.ex_message = probe.message;
                    if !probe.igneous.is_empty() && !probe.igneous.eq_ignore_ascii_case("mystery") {
                        session.igneous = probe.igneous;
                    }
                } else {
                    session.ex_status = "unlocked".to_string();
                    session.ex_message = "已自动提取表站与里站 Cookie！".to_string();
                }

                let summary = session.public_summary();
                let _ = config.save_session(session);
                let _ = app_clone.emit("auth-updated", &summary);
                let _ = window.close();
                break;
            }
        }
    });

    Ok(())
}

/// Refreshes ExHentai igneous cleanly using stored ipb_member_id + ipb_pass_hash
pub async fn refresh_ex_igneous(
    config: &Arc<ConfigStore>,
    network: &Arc<Network>,
) -> Result<(SessionSummary, ExProbeResult), String> {
    let mut session = config.get_session();
    if !session.is_logged_in() {
        return Err("尚未登录表站账号，请先在默认浏览器同步或登录 E-Hentai 账号。".into());
    }

    let probe = network.probe_exhentai_igneous(&session).await;
    session.ex_status = probe.status.clone();
    session.ex_message = probe.message.clone();
    if probe.status == "unlocked" && !probe.igneous.is_empty() {
        session.igneous = probe.igneous.clone();
    } else if probe.status == "mystery" {
        session.igneous = "mystery".to_string();
    }

    let summary = session.public_summary();
    config.save_session(session)?;
    Ok((summary, probe))
}

/// Parse locally without touching saved credentials or starting a network request.
pub fn parse_cookie_input(raw: &str) -> Result<SessionData, String> {
    let mut session = SessionData::default();
    for part in raw.split([';', '；', '\n', '\r']) {
        let part = part.trim().trim_start_matches('\u{feff}');
        let field = match part.split_once([':', '：']) {
            Some((name, rest)) if name.trim().eq_ignore_ascii_case("cookie") => rest,
            _ => part,
        };
        let Some((key, value)) = field.split_once(['=', ':', '：']) else {
            continue;
        };
        let key = key.trim().to_ascii_lowercase();
        let dest = match key.as_str() {
            "ipb_member_id" => &mut session.ipb_member_id,
            "ipb_pass_hash" => &mut session.ipb_pass_hash,
            "igneous" => &mut session.igneous,
            "sk" => &mut session.sk,
            _ => continue,
        };
        let value = value.trim();
        let value = value.strip_prefix('"').and_then(|v| v.strip_suffix('"')).unwrap_or(value);
        if value.is_empty() {
            continue;
        }
        if !dest.is_empty() && dest != value {
            return Err(format!("{key} 有多个不同的值，请只粘贴同一次登录的 Cookie。"));
        }
        value.clone_into(dest);
    }
    validate_cookie_input(session)
}

fn validate_cookie_input(mut session: SessionData) -> Result<SessionData, String> {
    let valid = |v: &str| {
        v.len() <= 256
            && v.bytes().all(|c| c.is_ascii_alphanumeric() || b"_-%.+".contains(&c))
    };
    let id = &session.ipb_member_id;
    if id.is_empty() || id == "0" || id.len() > 20 || !id.bytes().all(|b| b.is_ascii_digit()) {
        return Err("未识别有效账号，请检查 ipb_member_id。".into());
    }
    if session.ipb_pass_hash.len() < 8 || !valid(&session.ipb_pass_hash) {
        return Err("未识别完整登录密钥，请检查 ipb_pass_hash。".into());
    }
    if !valid(&session.sk) {
        return Err("请检查 sk 的格式。".into());
    }
    if !valid(&session.igneous) {
        return Err("请检查 igneous 的格式。".into());
    }
    if session.igneous.eq_ignore_ascii_case("mystery") || session.igneous.eq_ignore_ascii_case("expired") {
        session.igneous.clear();
    }
    Ok(session)
}

pub async fn import_cookies(
    config: &Arc<ConfigStore>,
    network: &Arc<Network>,
    raw_cookie: Option<String>,
    member_id: Option<String>,
    pass_hash: Option<String>,
    igneous: Option<String>,
) -> Result<SessionSummary, String> {
    // Never mix a paste with stale values from the manual form.
    let mut session = if let Some(raw) = raw_cookie.filter(|s| !s.trim().is_empty()) {
        parse_cookie_input(&raw)?
    } else {
        let field = |value: Option<String>| value.unwrap_or_default().trim().trim_matches('"').to_owned();
        validate_cookie_input(SessionData {
            ipb_member_id: field(member_id),
            ipb_pass_hash: field(pass_hash),
            igneous: field(igneous),
            ..SessionData::default()
        })?
    };

    if session.has_valid_igneous() {
        session.ex_status = "unlocked".into();
        session.ex_message = "已导入里站 Cookie。".into();
    } else {
        let probe = network.probe_exhentai_igneous(&session).await;
        session.ex_status = probe.status;
        session.ex_message = probe.message;
        if !probe.igneous.is_empty() && !probe.igneous.eq_ignore_ascii_case("mystery") {
            session.igneous = probe.igneous;
        }
    }

    let summary = session.public_summary();
    config.save_session(session)?;
    Ok(summary)
}
