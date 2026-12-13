<div align="center">

<img src="docs/images/icon.png" alt="CatViewer Icon" width="104" height="104" />

# CatViewer

**轻量、极速、苹果质感设计语言的跨端 E-Hentai / ExHentai 阅读器（Windows + Android + iOS / iPadOS）**  
**A fast, refined, Apple-inspired E-Hentai & ExHentai reader for Windows, Android, and iOS / iPadOS**

[![Release](https://img.shields.io/github/v/release/uncat2310/CatViewer?style=flat-square&color=0071e3)](https://github.com/uncat2310/CatViewer/releases/latest)
[![Windows](https://img.shields.io/badge/Windows%2010%2F11-Tauri%202%20%2B%20Rust-1f2937?style=flat-square)](https://github.com/uncat2310/CatViewer/releases/latest)
[![Android](https://img.shields.io/badge/Android%208.0%2B-Kotlin%20%2B%20Compose-1d8348?style=flat-square)](android/README.md)
[![iOS](https://img.shields.io/badge/iOS%20%2F%20iPadOS%2017%2B-Pure%20SwiftUI-f05138?style=flat-square)](ios/README.md)
[![License](https://img.shields.io/badge/license-GPL--3.0--only-157a3c?style=flat-square)](https://www.gnu.org/licenses/gpl-3.0.html)

**[简体中文](#简体中文) · [English](#english) · [Android 端文档](android/README.md) · [iOS / iPadOS 端文档](ios/README.md)**

</div>

---

## 简体中文

**CatViewer**（原 `EhViewer Desktop`）现已升级为统一的三端开源项目，同仓维护：

- **CatViewer Desktop（Windows）**：基于 **Rust + Tauri 2 + TypeScript** 打造的轻量绿色单文件桌面阅读器。
- **CatViewer Android（Android 8.0+）**：基于 **Kotlin + Jetpack Compose** 原生打造的轻量移动端阅读器（源码位于 [`android/`](android/) 目录，完整说明见 [`android/README.md`](android/README.md)）。
- **CatViewer iOS / iPadOS（iOS 17.0+）**：基于 **纯 Swift + SwiftUI（零第三方依赖）** 打造的原生 iPhone & iPad 通用阅读器（源码位于 [`ios/`](ios/) 目录，完整说明见 [`ios/README.md`](ios/README.md)）。

三端共用统一克制的视觉语言（[`DESIGN.md`](DESIGN.md) 清爽白瓷浅色 / 纯正 OLED 深色、统一猫猫品牌徽章与语义配色）、完整表/里站协议、高速预读缓存与 **GitHub Releases 自动检测更新**。

### 下载使用（三端最新：`v2.1.3`）

前往 [GitHub Releases](https://github.com/uncat2310/CatViewer/releases/latest) 直接下载对应平台成品：

| 平台 | 文件名 | 说明 |
| :--- | :--- | :--- |
| **Windows (x64)** | `CatViewer-Desktop_2.1.3_x64_portable.exe` | **绿色单文件免安装版** · 下载双击即用；支持跨平台 Release 精准检测与设置内一键原地替换更新，数据自动兼容保留于 `%LOCALAPPDATA%\org.ehviewer.desktop\` |
| **Android (8.0+)** | `CatViewer-Android_2.1.3.apk` | **约 2.1 MB 轻量原生安装包** · 沿用同签名无损覆盖升级；冷启动秒开、6 线程后台离线下载（无任务零驻留）、居中打孔全面屏无缝适配、标签跳转多级返回、书库默认云端收藏与子页记忆及内置 GitHub 自动更新 |
| **iOS / iPadOS (17.0+)** | `CatViewer-iOS_2.1.3.ipa` | **约 1.8 MB 纯 SwiftUI 通用安装包（iPhone & iPad）** · 零第三方依赖；支持 iPhone 底栏 / iPad 侧边栏自适应、四模式阅读器与外接键盘快捷键、Keychain 加密会话、HTTP/SOCKS5 代理、多线程离线下载与 CBZ/ZIP 导出（支持 Sideloadly / AltStore / SideStore / TrollStore 自签安装） |

> **系统要求**：Windows 端需 Windows 10 / 11 (x64) 及 WebView2 Runtime（Win11 自带）；Android 端需 Android 8.0 (API 26) 及以上；iOS / iPadOS 端需 iOS / iPadOS 17.0 及以上。

### 桌面端界面预览

> 说明：以下预览图均使用脱敏占位账号与原创示例插画渲染，不含任何个人隐私信息。

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/preview-gallery-light.png" alt="浅色画廊与毛玻璃筛选" />
      <br />
      <sub><b>画廊主视图（浅色）</b> · 居中对称顶栏、猫猫品牌头像、悬浮分类筛选与页码直跳</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/preview-reader.png" alt="沉浸式阅读器" />
      <br />
      <sub><b>沉浸式阅读器</b> · 悬浮毛玻璃胶囊、无嵌套极简下拉、定制进度条与点击跳页</sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/images/preview-settings-dark.png" alt="深色离线下载与账号设置" width="76%" />
      <br />
      <sub><b>离线下载与深色主题</b> · 固定列像素对齐下载行、就地刷新进度、一键阅读与 ZIP/CBZ 压缩包导出</sub>
    </td>
  </tr>
</table>

### 双端核心特性

#### Windows 桌面端（CatViewer Desktop）
- **极速图片与缓存引擎**：Rust 后端自定义 `ehimg://` 协议直连拉流，18 槽位 HTTP/2 缩略图并发预热、分池内存 LRU 缓存、异步磁盘缓存与 7 秒 H@H (`?nl=`) 自动切线重试。
- **表/里站与云端双轨收藏**：一键复用默认浏览器登录态或内置登录/导入 Cookie，自动探测 `igneous` 通行证；支持 0–9 云端彩色收藏夹、备注同步与离线本地收藏。
- **自动检测更新与原地替换**：启动静默检查 GitHub Releases，支持设置内一键下载校验、原子替换 exe 并自动重启，全程自动继承代理。
- **多模式阅读器与原图保护**：支持单页、日漫双页（RTL）、双页（LTR）、条漫四种模式；提供标准 / 优先原图 / 严格原图三档画质、实时配额进度条（`home.php`）与官方原包直下（`archiver.php`）。
- **离线下载与 CBZ/ZIP 导出**：多线程离线断点续传，纯 Rust UTF-8 引擎一键打包 `.zip` / `.cbz`。
- **Windows 11 原生打磨**：48px 无边框磨砂顶栏、单帧原子三态主题切换（跟随系统 / 浅色 / 深色）、侧栏猫猫品牌头像与登录状态指示点。

#### Android 移动端（CatViewer Android）
- **居中打孔全面屏无缝适配**：顶栏背景无缝向上包住打孔状态栏（零色差割线），向下滚动时自动淡出收起并切换顶部柔和渐隐遮罩；阅读器（含条漫模式）开启 `shortEdges / always` 真全面屏延伸，横竖屏均自动避让摄像头挖孔。
- **冷启动秒开 + 静默刷新（SWR）**：Keystore 解密、书库解析与 DNS 预热全异步移出主线程；画廊列表与详情支持轻量 JSON 快照秒开，封面缓存键统一零闪烁直出，过期内容后台无感刷新。
- **6 线程流水线后台下载（无任务零耗电）**：滑动窗口协程池 + `showkey` 预热 + 直写离线盘消除重复 I/O，显示实时下载速率；仅在存在下载任务时通过系统 WorkManager 按需挂载 `dataSync` 前台进度通知，任务结束即自动销毁零驻留，支持「仅在 Wi-Fi 下离线下载」。
- **丝滑翻页预读管线**：开箱预设推荐参数（12 页智能预读、1024 MB 缓存、6 线程离线下载、音量键/边缘点击翻页）；详情页并行预热前 4 页、`showpage` 平稳节流、5 路并发预载 + 3 路 GPU 硬件预解码 + 预载失败自动退避补载（彻底杜绝漏页）+ H@H 慢节点快切。
- **双色主题直通阅读器 & 顺手交互**：清爽白瓷浅色与纯正 OLED 纯黑深色；一屏免滑动 10 夹云端收藏弹窗、对称胶囊底部翻页栏、5×2 分类与语言快捷筛选、内置 GitHub 自动更新、官方原包直下与 CBZ/ZIP 导出。

### 桌面端快捷键

| 场景 | 快捷键 | 功能 |
| :--- | :--- | :--- |
| **全局** | `Ctrl + K` / `Ctrl + F` / `/` | 聚焦顶部搜索框（关键词、标签或画廊链接直达） |
| **全局** | `Ctrl + B` / `Ctrl + \` | 展开 / 收起左侧悬浮导航栏 |
| **全局** | `Ctrl + ,` / `Alt + ←` | 打开设置页 / 从画廊详情返回列表 |
| **阅读器** | `←` / `→` / `A` / `D` / `Space` / 滚轮 | 上一页 / 下一页（日漫双页自动适配阅读方向） |
| **阅读器** | `Home` / `End` | 跳至首页 / 末页 |
| **阅读器** | `F` / `H` / `R` / `Esc` | 全屏 / 隐藏控制栏 / 换线重载当前页 / 返回 |

### 关于里站（ExHentai）访问说明

- 桌面端与移动端均默认跟随系统代理 / VPN（也支持在设置中单独填写 HTTP / SOCKS5 代理）。
- 若已登录表站但里站无法解锁，请确保 `e-hentai.org` 与 `exhentai.org` 走清洁的非封禁代理节点，然后点击设置中的 **「刷新里站通行证」** 即可自动获取 `igneous`。

### 仓库结构与本地构建

```text
CatViewer/
├── src/               # Windows 桌面端前端 (TypeScript + Vite)
├── src-tauri/         # Windows 桌面端后端 (Rust + Tauri 2)
├── android/           # Android 移动端原生项目 (Kotlin + Jetpack Compose)
├── ios/               # iOS / iPadOS 原生项目 (纯 Swift + SwiftUI，零第三方依赖)
├── DESIGN.md          # 跨端统一设计系统与语义 Token 规范
└── docs/              # 文档与脱敏界面预览图
```

**构建 Windows 桌面端**（需要 Node.js 20+、Rust Stable MSVC、WebView2）：
```bash
npm ci
npm run build
cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path src-tauri/Cargo.toml
cargo build --manifest-path src-tauri/Cargo.toml --release --features custom-protocol
# 产物位于 src-tauri/target/release/catviewer-desktop.exe
```

**构建 Android 移动端**（需要 JDK 17、Android SDK 36）：
```powershell
cd android
.\gradlew.bat :app:testDebugUnitTest :app:lintRelease :app:assembleRelease
# 产物位于 android/app/build/outputs/apk/release/
```

**构建 iOS / iPadOS 端**（需要 macOS 与 Xcode 16+，零外部依赖）：
```bash
cd ios
xcodebuild build -project CatViewer.xcodeproj -scheme CatViewer -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO
```

---

## English

**CatViewer** (formerly `EhViewer Desktop`) is a unified cross-platform open-source client for **E-Hentai** and **ExHentai** in one monorepo:

- **CatViewer Desktop (Windows)**: A fast, portable single-EXE desktop reader built with **Rust, Tauri 2, and TypeScript**.
- **CatViewer Android (Android 8.0+)**: A lightweight (~2 MB) native mobile reader built with **Kotlin & Jetpack Compose** (located in [`android/`](android/), see [`android/README.md`](android/README.md) for mobile details).
- **CatViewer iOS & iPadOS (iOS 17.0+)**: A lightweight (~1.8 MB), zero-dependency native universal client for iPhone & iPad built with **pure Swift & SwiftUI** (located in [`ios/`](ios/), see [`ios/README.md`](ios/README.md)).

All three clients share a restrained Apple-inspired design language ([`DESIGN.md`](DESIGN.md): Porcelain Light / pure OLED Black Dark, unified cat brand emblem, semantic tokens), high-speed prefetching and failover pipelines, full Cloud & Local Favorites, Official Archive downloads, and built-in **GitHub Releases update checks**.

### Download (Latest: `v2.1.3` for Windows, Android & iOS)

Download from [GitHub Releases](https://github.com/uncat2310/CatViewer/releases/latest):

| Platform | Asset | Notes |
| :--- | :--- | :--- |
| **Windows (x64)** | `CatViewer-Desktop_2.1.3_x64_portable.exe` | **Portable single EXE** — zero install, double-click to run; platform-aware in-app auto-update with atomic swap. Preserves existing `%LOCALAPPDATA%\org.ehviewer.desktop\` data seamlessly. |
| **Android (8.0+)** | `CatViewer-Android_2.1.3.apk` | **~2.1 MB native APK** — in-place upgrade compatible; instant cold-start SWR snapshots, 6-thread pipeline background downloads (zero idle drain), centered punch-hole full-screen UI, multi-step tag-jump back stack, Cloud-first persistent Library tabs, and built-in GitHub auto-update. |
| **iOS / iPadOS (17.0+)** | `CatViewer-iOS_2.1.3.ipa` | **~1.8 MB pure SwiftUI universal IPA** — zero third-party dependencies; adaptive iPhone tab bar & iPad sidebar-adaptable navigation, 4-mode reader with iPad keyboard shortcuts, Keychain session storage, HTTP/SOCKS5 proxy, multi-threaded offline downloads, and CBZ/ZIP export. |

### Highlights

- **CatViewer Desktop (Windows)**:
  - Custom Rust `ehimg://` protocol with 18-slot HTTP/2 thumbnail pre-warmer, split RAM LRU + async disk cache, and 7s H@H (`?nl=`) failover.
  - One-click browser session sync, built-in WebView2 login, and cookie import with automatic `igneous` probing.
  - Cloud Favorites (0–9 color-coded folders + notes) & offline Local Favorites, Standard / Prefer Original / Strict Original quality modes, live Image Limits meter (`home.php`), Official Archive streaming download (`archiver.php`), and ZIP/CBZ export.
  - Built-in GitHub Releases auto-update check & atomic portable EXE self-replacement.
- **CatViewer Android (Android 8.0+)**:
  - Seamless centered punch-hole full-screen adaptation (`shortEdges` / `always` cutout mode, unified top header wrapping the status bar with zero color seam, soft top fade scrim on scroll, and full-bleed immersive reader).
  - Instant cold-start UX: off-main-thread Keystore/storage/DNS warmup, fast JSON catalog snapshots with Stale-While-Revalidate background refresh, unified Coil RGB565 cover caching, and anti-flash skeleton cards.
  - 6-thread sliding-window background download engine with live transfer rate, zero-double-write storage, Wi-Fi-only toggle, and on-demand WorkManager `dataSync` foreground notification (zero idle background services).
  - Reliable prefetch pipeline: 12-page smart prefetch, paced `showpage` API calls, automatic self-healing retry for transient prefetch drops, 3-way GPU hardware pre-decode, plus single-screen 10-folder Cloud Favorites sheet, symmetrical pagination capsule, and built-in GitHub auto-update.

### Build from Source

```bash
# Windows Desktop (Node.js 20+, Rust Stable MSVC)
npm ci
npm run build
cargo test --manifest-path src-tauri/Cargo.toml
cargo build --manifest-path src-tauri/Cargo.toml --release --features custom-protocol

# Android Mobile (JDK 17, Android SDK 36)
cd android
./gradlew :app:testDebugUnitTest :app:lintRelease :app:assembleRelease
```

### License

Distributed under the [GPL-3.0-only](https://www.gnu.org/licenses/gpl-3.0.html) license.
