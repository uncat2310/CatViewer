<div align="center">

# CatViewer Android

**轻量、丝滑、苹果质感原生 Android E-Hentai / ExHentai 阅读器**  
**A lightweight, Apple-inspired native Android reader for E-Hentai & ExHentai**

[![Release](https://img.shields.io/github/v/release/uncat2310/CatViewer?style=flat-square&color=0071e3)](https://github.com/uncat2310/CatViewer/releases/latest)
[![Android](https://img.shields.io/badge/Android-8.0%2B%20(API%2026)-1d8348?style=flat-square)](https://github.com/uncat2310/CatViewer/releases/latest)
[![Stack](https://img.shields.io/badge/Kotlin-Jetpack%20Compose-7f52ff?style=flat-square)](https://developer.android.com/compose)

**[简体中文](#简体中文) · [English](#english) · [返回主仓库 README](../README.md)**

</div>

---

## 简体中文

**CatViewer Android** 是与 [CatViewer Desktop](../README.md) 同源的原生 Android 客户端（APK 体积仅约 **2 MB**），使用 **Kotlin + Jetpack Compose + OkHttp + Coil + WorkManager** 构建，在还原桌面端完整能力的同时，针对高刷手机单手操作与阅读流畅度做了深度重构。

### 核心特性

- **居中打孔全面屏与苹果质感交互**：
  - 顶栏背景无缝向上包住打孔状态栏（零色差硬割线），居中 `表站 | 里站` GPU 弹簧滑块与居中挖孔中轴对齐；向下滑动时顶栏淡出收起并切换为顶部柔和渐隐遮罩，底部 56dp 悬浮玻璃胶囊 Dock 同步隐藏。
  - 开启系统 `shortEdges / always` 全面屏挖孔延伸，阅读器（含条漫模式）可真正铺满屏幕边缘，且横竖屏控制栏均自动避让摄像头挖孔。
  - 底部翻页栏采用全圆角对称胶囊设计，云端收藏弹窗 10 个收藏夹一屏全览、保存按钮固定置底免滑动。
- **冷启动秒开与无感静默更新（SWR）**：
  - 启动时将 Keystore 解密、书库解析、WorkManager 初始化与 DNS 预热全部移至后台 IO 线程，实测冷启 ~120ms。
  - 列表与详情均采用轻量 JSON 快照秒开 + 过期后台静默刷新，预热与列表封面均开启 RGB565 硬解缓存与快速出图。
- **双色清爽主题直通阅读器**：
  - **浅色模式**：白瓷灰背景（`#F7F7F9`）+ 纯白卡片 + 苹果蓝强调色；阅读页同步采用纯白纸面（`#FFFFFF`）与磨砂白悬浮控制胶囊。
  - **深色模式**：纯正 OLED 纯黑（`#000000`）+ 中性炭黑卡片与阅读器控制栏（`#141416` / `#1C1C1E`），零藏青色偏，分段滑块遵循 iOS 深色高亮层级。
- **极速翻页预读 & 6 线程省电后台下载**：
  - 默认已配置推荐参数：12 页智能预读、1024 MB 磁盘缓存、**6 线程**离线下载（最高 8 线程；优先原图限 2 线程、严格原图限 1 线程）、点击边缘/音量键翻页、15 分钟元数据缓存。
  - 阅读预载采用 `showpage` 平稳节流、5 路并发预载 + 3 路 GPU 硬件预解码 + 瞬时失败自动退避补载（杜绝漏页）+ 4s 连接 / 6s 读超时 H@H 快切。
  - 离线下载升级为滑动窗口协程池直写离线盘并实时显示网速；仅在存在下载任务时通过 WorkManager 启用 `dataSync` 静默前台进度通知，无任务时自动关闭零后台驻留，支持「仅在 Wi-Fi 下离线下载」。
- **内置 GitHub 自动检测与一键安装更新**：
  - 在「设置 → 软件更新」中支持开启启动时静默检测更新、手动检查、查看更新日志、实时进度条下载 APK（严格校验 GitHub HTTPS 域名与 APK 魔数）并自动唤起系统安装器完成原地升级。
- **筛选、收藏、归档与离线导出**：
  - 5×2 直观分类筛选弹窗，内置 **全部 / 中文 / 日语 / 英语** 语言快捷筛选与「常用漫画 / 反选 / 重置」。
  - 支持表/里站切换（已登表站切里站时自动补拉 `igneous`）、网页登录与 Cookie 导入（Android Keystore AES-GCM 加密存储）。
  - 完整支持 0–9 云端收藏夹同步、本地收藏与阅读历史、官方原包归档下载（`archiver.php`）、实时配额查询（`home.php`）以及离线下载导出 `.cbz` / `.zip`。

### 下载安装

前往 [Releases 页面](https://github.com/uncat2310/CatViewer/releases/latest) 下载最新 `CatViewer-Android_2.1.13.apk` 直接安装（旧版用户可直接无损覆盖升级，保留所有登录态、收藏与离线记录）。

### 本地构建与测试

需要 **JDK 17** 与 **Android SDK 36**（可直接用 Android Studio 打开 `android/` 目录，或在命令行构建）：

```powershell
# 运行单元测试、零警告 Release Lint 与 R8 Release 构建
.\gradlew.bat :app:testDebugUnitTest :app:lintRelease :app:assembleRelease
```

> Release 构建默认开启 R8 压缩与资源裁剪，输出未签名 APK 位于 `app/build/outputs/apk/release/`；签名密钥与个人会话均不入库。

---

## English

**CatViewer Android** is the companion native Android client (~2 MB APK) in the [CatViewer](../README.md) monorepo, built with **Kotlin, Jetpack Compose, OkHttp, Coil, and WorkManager**.

### Key Features

- **Seamless Punch-Hole Full-Screen & Apple-Inspired Mobile UI**: Top header wraps the centered punch-hole status bar seamlessly (zero color seam), morphing into a soft translucent fade on downward scroll while auto-hiding the floating 56dp glass tab dock. Enables `shortEdges` / `always` display cutout mode for full-bleed reading, with a symmetrical pagination capsule and a single-screen 10-folder Cloud Favorites sheet with pinned bottom save controls.
- **Instant Cold-Start & Stale-While-Revalidate (SWR)**: Moves Keystore decryption, store parsing, WorkManager init, and DNS prewarm off the Main Thread (~120ms cold start). Persists fast JSON catalog snapshots (~3ms read) with silent background refresh and RGB565 Coil cover caching with prewarming.
- **Dual-Theme Reader (No Navy Cast)**: Porcelain Light mode renders the reader on pure white paper (`#FFFFFF`) with frosted light HUD capsules; Dark mode uses pure OLED black (`#000000`) and neutral charcoal (`#1C1C1E`) controls across the entire app.
- **High-Speed Prefetch & 6-Thread Zero-Idle Background Downloads**: Out-of-the-box recommended defaults (12-page prefetch, 1024 MB cache, 6-thread sliding-window offline downloads with live speed display, Wi-Fi-only toggle, tap-zone & volume-key turns), paced `showpage` calls, automatic retry for transient prefetch drops, 3-way GPU pre-decode, and on-demand WorkManager `dataSync` foreground notification that terminates cleanly with zero idle background footprint.
- **Built-In GitHub Auto-Update**: Checks `uncat2310/CatViewer` GitHub Releases quietly on startup or manually from **Settings → Software Update**, strictly validates HTTPS GitHub domains and APK magic bytes, shows live download progress, and launches the Android system package installer via `FileProvider`.
- **Full Feature Parity**: 5×2 category + quick language filter sheet, automatic ExHentai `igneous` pass refresh, Android Keystore AES-GCM encrypted session storage, Cloud & Local Favorites, Official Archive download, live Image Limits quota check, and offline CBZ/ZIP export.

### Build & Test

Requires **JDK 17** and **Android SDK 36**:

```bash
./gradlew :app:testDebugUnitTest :app:lintRelease :app:assembleRelease
```

### License

Distributed under the [GPL-3.0-only](https://www.gnu.org/licenses/gpl-3.0.html) license.
