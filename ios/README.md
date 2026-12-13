<div align="center">

# CatViewer iOS & iPadOS

**轻量、原生、纯 SwiftUI 打造的 iPhone & iPad E-Hentai / ExHentai 阅读器**  
**A pure SwiftUI native E-Hentai & ExHentai reader for iPhone & iPad**

[![iOS](https://img.shields.io/badge/iOS%20%2F%20iPadOS-17.0%2B-0071e3?style=flat-square)](../README.md)
[![Stack](https://img.shields.io/badge/Swift%205.10-Pure%20SwiftUI-f05138?style=flat-square)](https://developer.apple.com/xcode/swiftui/)
[![Dependencies](https://img.shields.io/badge/Third--Party%20Deps-Zero-1d8348?style=flat-square)](../README.md)

**[简体中文](#简体中文) · [English](#english) · [返回主仓库 README](../README.md)**

</div>

---

## 简体中文

**CatViewer iOS** 是与 [CatViewer Desktop / Android](../README.md) 同源的纯原生苹果端客户端，**零第三方依赖**，完全基于 **Swift + SwiftUI + Foundation + Security (Keychain) + Network + ImageIO + WebKit** 构建，同时深度适配 **iPhone** 与 **iPad**（支持横竖屏、分屏多任务与外接键盘）。

### 核心特性

- **原生 iPhone & iPad 自适应架构**：
  - **iPhone / 紧凑宽度**：原生底部 4 标签 `TabView`（浏览 / 书库 / 下载 / 设置）、边缘右滑返回 `NavigationStack`、2 列自适应画廊网格与详细列表切换。
  - **iPad / 常规宽度**：iPadOS 18+ 原生 `.sidebarAdaptable` 悬浮顶栏与侧边栏一键切换（iPadOS 17 自动回退原生 `NavigationSplitView` 侧边栏）；4–6 列多栏画廊网格、宽屏详情页布局、以及外接键盘阅读快捷键（`←` / `→` / `Space` / `H` / `R` / `Esc`）。
- **统一克制的双色视觉体系**：
  - 严格对齐 [`DESIGN.md`](../DESIGN.md) 语义 Token：清爽白瓷浅色（`#F7F7F9` / 纸面 `#FFFFFF`）与纯正 OLED 深色（`#000000`），全面适配系统 Dynamic Type、减弱动态效果（Reduce Motion）与降低透明度（Reduce Transparency）。
- **零第三方依赖的完整协议与缓存引擎**：
  - 内置纯 Swift HTML5 DOM 解析器（`HTMLDocument` + `HTMLParser`），完整解析表/里站 4 种列表布局、画廊详情、标签组、评论、预览雪碧图裁剪（`ImageIO`）、图片配额（`home.php`）、0–9 云端收藏夹与官方归档（`archiver.php`）。
  - 会话 Cookie 通过系统 **Keychain** 加密保存；支持内置受限域名 `WKWebView` 网页登录与 Cookie 导入，切里站时自动刷新 `igneous` 通行证；支持 iOS 17 原生 HTTP / SOCKS5 自定义代理（`ProxyConfiguration`）。
  - 双层内存 + 磁盘缓存、SWR 目录 JSON 快照秒开、`showpage` 并发节流与 H@H 慢节点 `?nl=` 自动切线重试。
- **沉浸式四模式阅读器与多线程离线下载**：
  - 支持 **单页翻页 / 双页日漫 RTL / 双页 LTR / 条漫滚动** 四种模式、双指缩放 + 双击定点 2.4× 缩放、点击左右边缘翻页、12 页智能预读与自愈退避补载、以及单页保存至系统相册 / 文件。
  - 滑动窗口多线程离线下载（支持 2–8 线程、实时网速显示、仅 Wi-Fi 开关与暂停续传），内置纯 Swift PKZIP 引擎一键导出 `.cbz` / `.zip`。

### 本地构建与测试

需要 **macOS + Xcode 16+**（iOS 17.0+ SDK），无需 CocoaPods 或 SwiftPM 下载依赖：

1. 直接用 Xcode 打开 [`CatViewer.xcodeproj`](CatViewer.xcodeproj)，选择开发团队（Signing & Capabilities）即可运行到 iPhone / iPad 真机或模拟器。
2. 命令行构建与运行单元测试：

```bash
cd ios

# 编译 iOS Simulator 并运行全部核心单元测试
xcodebuild test \
  -project CatViewer.xcodeproj \
  -scheme CatViewer \
  -destination 'platform=iOS Simulator,name=iPhone 16'

# 构建无签名 Release .app（可用于自签名 / TrollStore / AltStore 打包 IPA）
xcodebuild build \
  -project CatViewer.xcodeproj \
  -scheme CatViewer \
  -configuration Release \
  -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO
```

---

## English

**CatViewer iOS & iPadOS** is the native Apple companion client in the [CatViewer](../README.md) monorepo, built with **100% pure Swift & SwiftUI** and **zero third-party dependencies** (`Foundation`, `SwiftUI`, `Security`, `Network`, `ImageIO`, `WebKit`).

### Highlights

- **Universal iPhone & iPad Adaptation**: Native bottom `TabView` on iPhone, iPadOS 18+ `.sidebarAdaptable` floating tab bar / sidebar (with iPadOS 17 `NavigationSplitView` fallback), adaptive multi-column cover grids, multi-step `NavigationStack` tag/uploader browsing, and iPad hardware keyboard shortcuts (`←`, `→`, `Space`, `H`, `R`, `Esc`).
- **Zero-Dependency Engine**: Pure-Swift HTML5 DOM parser, Keychain-encrypted session storage, native iOS 17 HTTP/SOCKS5 `ProxyConfiguration`, SWR catalog snapshots, `ImageIO` downsampling + sprite cropping, paced `showpage` + H@H `?nl=` failover, multi-threaded offline downloads with `NWPathMonitor` Wi-Fi gate, and a pure-Swift PKZIP STORE `.cbz`/`.zip` exporter.
- **Immersive 4-Mode Reader**: Single Page, Double-Page RTL (Manga), Double-Page LTR, and Webtoon Scroll with pinch/double-tap zoom, tap zones, floating material HUD capsules, and 12-page priority prefetching.

### Build & Test

Open [`CatViewer.xcodeproj`](CatViewer.xcodeproj) in **Xcode 16+** (zero external packages to fetch) or run:

```bash
cd ios
xcodebuild test -project CatViewer.xcodeproj -scheme CatViewer -destination 'platform=iOS Simulator,name=iPhone 16'
```
