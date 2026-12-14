<div align="center">
  <img src="docs/images/icon.png" width="72" height="72" alt="">
  <h1>CatViewer</h1>
  <p>E-Hentai / ExHentai 画廊阅读器。搜画廊、收藏、离线下载，下次打开时接着读。</p>
  <p><a href="#界面预览">界面预览</a> · <a href="#阅读与书库">快速上手</a> · <a href="#从源码构建">开发指南</a> · <a href="#english">English</a></p>
</div>

## 下载与安装

**[v3.0.0][release]** · 按设备点击下方链接即可下载。GitHub 的 `Code → Download ZIP` 和 `Source code` 是源码，安装时用不到。

| 下载安装包 | 系统要求与安装方法 |
| --- | --- |
| **[下载 Mac 版][mac]** · DMG | macOS 15+，Apple 芯片和 Intel 通用。打开 DMG，拖到「应用程序」，推出磁盘后启动。[首次打开](macos/README.md#安装和更新) |
| **[下载 Windows 版][win]** · EXE | Windows 10 / 11 x64。将便携版保存到固定文件夹，双击运行。需要 [WebView2](docs/windows.md#安装和更新)。 |
| **[下载 Android 版][android]** · APK | Android 8.0+ 手机和平板。下载后在设备上打开 APK，按系统提示安装。[安装说明](android/README.md#安装和更新) |
| **[下载 iPhone / iPad 版][ios]** · IPA | iOS / iPadOS 17+。手机和平板通用，**需自行签名**。[安装说明](ios/README.md#安装和更新) |

Mac 版采用本地签名，未经 Apple 公证。可在[发布页][release]核对文件的 SHA-256，或查看[历史版本](https://github.com/uncat2310/CatViewer/releases)。

## 界面预览

以下为 macOS 客户端的示例画册。其他平台使用各自的系统控件。

**书库** · 按封面找画册，或从侧栏进入阅读历史、收藏和下载。Mac 上单击封面看详情，双击直接阅读。

![macOS 浅色书库，左侧为导航栏，右侧为本地收藏的封面网格](docs/images/macos-library.png)

**阅读器** · 可选单页、双页和连续滚动。看跨页画面时可以切换左右阅读方向，也可以直接点缩略图跳页。

![macOS 深色阅读窗口，双页画面旁显示缩略图，底部可拖动阅读进度](docs/images/macos-reader.png)

<details>
<summary>展开查看列表模式和阅读设置</summary>

![列表模式下的画廊分类、页数和阅读进度](docs/images/macos-list.png)

<img src="docs/images/macos-settings.png" width="480" alt="阅读设置中的翻页效果、画质、预读与下载选项">

</details>

## 阅读与书库

- **找画廊**　输入标题、标签或粘贴画廊链接。打开详情后，可以从首页或某一张预览图开始阅读。
- **接着读**　在「阅读历史」找回上次的位置。本地收藏和历史保存在当前设备。云端收藏使用站点账号，表站和里站的访问权限由站点分别决定。
- **离线读**　下载完成后，从「下载」打开。需要把画册带到其他阅读器时，可导出 CBZ 或 ZIP。
- **读本地文件**　Mac 上按 `⌘O` 打开图片、文件夹、CBZ 或 ZIP，也能直接拖进书库。

[Mac 快捷键和登录](macos/README.md#使用) · [Windows 快捷键](docs/windows.md#快捷键) · [Android 翻页和下载](android/README.md#阅读和下载) · [iPad 分屏与键盘](ios/README.md#阅读和下载)

## 从源码构建

四个客户端在同一仓库独立构建。Mac 和 iOS 共用 Swift 核心，Windows 和 Android 各自实现网络、存储与阅读逻辑。

| 平台 | 从哪里读代码 | 构建与测试 |
| --- | --- | --- |
| macOS | [SwiftUI 窗口与命令](macos/Sources/CatViewerApp.swift) → [应用状态](macos/Sources/MacModel.swift) → [阅读器](macos/Sources/Reader.swift) | [Xcode · 通用 DMG](macos/README.md#构建和测试) |
| Windows | [TypeScript 界面](src/main.ts) → [Tauri 调用](src/api.ts) → [Rust 命令](src-tauri/src/main.rs) | [Vite + Cargo · EXE](docs/windows.md#构建和测试) |
| Android | [Compose 入口](android/app/src/main/java/org/ehviewer/mobile/MainActivity.kt) → [ReaderViewModel](android/app/src/main/java/org/ehviewer/mobile/ReaderViewModel.kt) → [GalleryRepository](android/app/src/main/java/org/ehviewer/mobile/GalleryRepository.kt) | [Gradle · APK](android/README.md#构建和测试) |
| iOS / iPadOS | [SwiftUI 导航](ios/CatViewer/App/RootView.swift) → [应用状态](ios/CatViewer/App/AppState.swift) → [阅读器](ios/CatViewer/Features/Reader/ReaderView.swift) | [Xcode · iPhone 和 iPad](ios/README.md#构建和测试) |

**Apple 平台共享代码**位于 [ios/CatViewer/Core](ios/CatViewer/Core/)。排查请求可从 [NetworkClient](ios/CatViewer/Core/NetworkClient.swift) 和 [GalleryRepository](ios/CatViewer/Core/GalleryRepository.swift) 入手，排查书库落盘可看 [Stores](ios/CatViewer/Core/Stores.swift)。Mac 工程按相对路径引用这些文件，请同时保留 `macos/` 和 `ios/`。

历史测试记录 · [Mac 书库与保存耗时](docs/macos-2.1.24.md) · [Windows、Android 和 iOS 性能对照](docs/performance-2.1.16.md)

## English

CatViewer is an E-Hentai / ExHentai gallery reader with local history, favorites, offline downloads and CBZ/ZIP export. The [screenshots](#界面预览) show the Mac app with sample artwork.

**Download v3.0.0** · [Mac DMG][mac] · [Windows x64 EXE][win] · [Android APK][android] · [iPhone / iPad IPA][ios]

The universal Mac build requires macOS 15 or later. It is locally signed and has not been notarized by Apple. Windows 10/11 requires WebView2. Android requires 8.0 or later. The iOS/iPadOS 17+ package is unsigned and requires signing before installation. [Release notes and SHA-256 checksums][release]

## License

[GNU GPL-3.0-only](https://www.gnu.org/licenses/gpl-3.0.html)

[release]: https://github.com/uncat2310/CatViewer/releases/tag/v3.0.0
[mac]: https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-macOS-Universal.dmg
[win]: https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-Desktop_3.0.0_x64_portable.exe
[android]: https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-Android_3.0.0.apk
[ios]: https://github.com/uncat2310/CatViewer/releases/download/v3.0.0/CatViewer-iOS_3.0.0.ipa
