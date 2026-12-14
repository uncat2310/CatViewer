<div align="center">
  <img src="docs/images/icon.png" width="88" height="88" alt="CatViewer">
  <h1>CatViewer</h1>
  <p>E-Hentai / ExHentai 画廊阅读器，支持 macOS、Windows、Android 和 iOS / iPadOS。</p>
  <p><a href="#下载与安装">下载与安装</a> · <a href="#阅读与书库">阅读与书库</a> · <a href="#从源码构建">从源码构建</a> · <a href="#english">English</a></p>
</div>

![CatViewer 在 macOS 上以浅色网格展示本地收藏](docs/images/macos-library.png)

## 下载与安装

[v3.0.0](https://github.com/uncat2310/CatViewer/releases/tag/v3.0.0) 同时提供四个平台的安装包。请按设备选择下载。

| 平台 | 安装包 | 系统要求与安装方式 |
| --- | --- | --- |
| **macOS** | [v3.0.0 · 通用 DMG](https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-macOS-Universal.dmg) | macOS 15+，支持 Apple 芯片与 Intel。打开磁盘映像，将 CatViewer 拖入「应用程序」。 |
| **Windows** | [v3.0.0 · 便携 EXE](https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-Desktop_3.0.0_x64_portable.exe) | Windows 10 / 11 x64，需 WebView2。下载后直接运行。 |
| **Android** | [v3.0.0 · APK](https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-Android_3.0.0.apk) | Android 8.0+。在手机或平板上打开 APK 安装。 |
| **iPhone / iPad** | [v3.0.0 · 通用 IPA](https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-iOS_3.0.0.ipa) | iOS / iPadOS 17+。IPA 未签名，需自行签名安装。 |

Mac 安装包使用本地签名，未经 Apple 公证。首次打开前请核对 [发布页的 SHA-256](https://github.com/uncat2310/CatViewer/releases/tag/v3.0.0)。从 2.1.24 或更早版本升级时，需退出旧版并手动替换一次。2.1.25 起，确认安装后应用会自动更新并重启。详见 [Mac 安装指引](macos/README.md)。

## 阅读与书库

搜索标题、标签或粘贴画廊链接，打开详情后就能从首页、上次读到的位置或指定预览页开始阅读。单页、左右双页和连续滚动适合不同的画幅与阅读方向。

![Mac 深色阅读窗口，左侧为双页画面，右侧为缩略图，底部为进度条](docs/images/macos-reader.png)

**本地收藏** 和阅读历史保存在当前设备。**云端收藏** 使用站点账号，可按收藏夹查找和整理。表站和里站的访问权限由站点分别决定。离线下载适合断网阅读，也可将已下载的画廊导出为 CBZ 或 ZIP。

| 客户端 | 常用操作 |
| --- | --- |
| [macOS](macos/README.md) | 按 `⌘O` 打开图片、文件夹、CBZ 或 ZIP。单击画廊查看详情，双击阅读。`⌘2` 显示缩略图，`⌘G` 跳页。 |
| Windows | `Ctrl+K` 聚焦搜索，`Ctrl+B` 切换侧栏。在阅读器中按 `F` 全屏，`H` 隐藏控制栏，`Esc` 返回。 |
| [Android](android/README.md) | 点按左右边缘或使用音量键翻页。下载可在后台继续，也可以限制为仅 Wi-Fi 下载。 |
| [iOS / iPadOS](ios/README.md) | iPhone 通过底部标签切换分区，iPad 支持侧栏、分屏和外接键盘。双指缩放，双击还原或放大。 |

<details>
<summary>查看 Mac 列表模式与阅读设置</summary>

![列表中的画廊、分类、页数和阅读进度](docs/images/macos-list.png)

<img src="docs/images/macos-settings.png" width="480" alt="阅读设置中的翻页效果、画质、预读与下载选项">

</details>

页面截图均来自 macOS 客户端，使用示例画册演示。其他平台沿用各自的系统控件和布局。

## 从源码构建

| 平台 | 代码与工具 | 构建说明 |
| --- | --- | --- |
| macOS | [SwiftUI 与 AppKit](macos/) | [构建、测试与生成 DMG](macos/README.md#构建和测试) |
| Windows | [TypeScript 与 Vite](src/) · [Tauri 2 与 Rust](src-tauri/) | 在仓库根目录执行下方命令 |
| Android | [Kotlin 与 Jetpack Compose](android/) | [Android 开发说明](android/README.md) |
| iOS / iPadOS | [SwiftUI 与 UIKit](ios/) | [iPhone 与 iPad 开发说明](ios/README.md) |

Mac 工程直接引用 `ios/CatViewer/` 下的通用模型、解析、网络、缓存和阅读代码。请保留两个目录的相对位置。

<details>
<summary>Windows 构建与测试命令</summary>

准备 Node.js 20+、Rust Stable MSVC 工具链、Visual Studio C++ 构建工具和 WebView2。

```powershell
npm ci
npm run build
cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path src-tauri/Cargo.toml
cargo build --manifest-path src-tauri/Cargo.toml --release --features custom-protocol
```

生成的程序位于 `src-tauri/target/release/catviewer-desktop.exe`。

</details>

[macOS 2.1.24 性能与验证记录](docs/macos-2.1.24.md) · [2.1.16 跨平台测试](docs/performance-2.1.16.md) · [全部版本](https://github.com/uncat2310/CatViewer/releases)

## English

CatViewer is an E-Hentai and ExHentai gallery reader for [macOS](macos/README.md), [Windows](src-tauri/), [Android](android/README.md), and [iPhone and iPad](ios/README.md). Search galleries, organize favorites, resume reading, and export offline downloads to CBZ or ZIP. The Mac app also opens local images, folders and archives in separate reading windows.

Use the [platform download table](#下载与安装) to get the correct build. Releases ship independently. The universal Mac app is locally signed and has not been notarized by Apple. The iPhone and iPad package requires signing before installation. All screenshots show the Mac app with sample artwork.

## License

[GNU GPL-3.0-only](https://www.gnu.org/licenses/gpl-3.0.html)
