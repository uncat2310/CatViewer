<div align="center">
  <img src="docs/images/icon.png" width="72" height="72" alt="">
  <h1>CatViewer</h1>
  <p>E-Hentai / ExHentai 画廊阅读器。搜画廊、收藏、离线下载，下次打开时接着读。</p>
  <p><a href="#界面预览">界面预览</a> · <a href="#阅读与书库">快速上手</a> · <a href="#从源码构建">开发指南</a> · <a href="#english">English</a></p>
</div>

## 下载与安装

选择设备直接下载。GitHub 的 `Download ZIP` 和 `Source code` 是源码，无需下载。

| 点击下载 | 系统要求与安装方法 |
| --- | --- |
| **[Mac · DMG · 3.1.17][mac]** | macOS 15+，Apple 芯片和 Intel 通用。拖入「应用程序」。[首次打开](macos/README.md#安装和更新) |
| **[Windows · EXE · 3.1.17][win]** | Windows 10 / 11 x64。双击运行便携版，需要 [WebView2](docs/windows.md#安装和更新)。 |
| **[Android · APK · 3.1.17][android]** | Android 8.0+。在手机或平板上打开 APK。[安装说明](android/README.md#安装和更新) |
| **[iPhone&nbsp;/&nbsp;iPad&nbsp;·&nbsp;IPA · 3.1.17][ios]** | iOS / iPadOS 17+。手机和平板通用，**需自行签名**。[安装说明](ios/README.md#安装和更新) |

Mac 版未经 Apple 公证。 [Mac 版说明与校验值][mac-release] · [其他平台说明与校验值][release] · [历史版本](https://github.com/uncat2310/CatViewer/releases)

## 界面预览

以下为 macOS 客户端的示例画册。其他平台使用各自的系统控件。

**书库** · 按封面找画册，或从侧栏进入阅读历史、收藏和下载。Mac 上单击封面看详情，双击直接阅读。

![macOS 浅色书库，左侧为导航栏，右侧为本地收藏的封面网格](docs/images/macos-library.png)

**阅读器** · 可选单页、双页和连续滚动。看跨页画面时可以切换左右阅读方向，也可以直接点缩略图跳页。阅读页自动播放 GIF 和动态 WebP（动态 WebP 需要 Android 9 或更高版本），缩略图保持静态。

![macOS 深色阅读窗口，双页画面旁显示缩略图，底部可拖动阅读进度](docs/images/macos-reader.png)

<details>
<summary>展开查看列表模式和阅读设置</summary>

![列表模式下的画廊分类、页数和阅读进度](docs/images/macos-list.png)

<img src="docs/images/macos-settings.png" width="480" alt="阅读设置中的翻页效果、画质、预读与下载选项">

</details>

## 阅读与书库

- **找画廊**　输入标题、标签或粘贴画廊链接。打开详情后，可以从首页或某一张预览图开始阅读。
- **看标签**　详情页显示中文译名，点击按原标签搜索。Mac 上单击封面，展开右侧详情中的「标签」。
- **设置标签颜色**　在「设置 → 账号 → 标签配色」打开 [My Tags](https://e-hentai.org/mytags)，用与客户端相同的账号启用标签组、添加标签并保存颜色。刷新画廊后，封面左上角的圆点表示命中配色。列表优先显示带底色的标签名。分类旁的小圆点表示画廊类别。
- **关注或隐藏**　在 My Tags 勾选 Watched 可以关注语言、画师等标签。勾选 Hidden 可以过滤匹配项。仅设置颜色不会自动关注或屏蔽。保存后回到客户端刷新，确认两边使用同一账号和站点。登录信息缺少站点配置时，客户端会向表站补取设置 Cookie。
- **跳到指定页**　在阅读器里点页码，输入目标页。隐藏控制栏后，右下角仍会显示可点击的页码。
- **切换布局**　浏览页工具栏用同一个按钮切换视图。看到列表图标时，点一下切到列表，再点网格图标切回封面。安卓手机的按钮在右上角、分类筛选旁，书库与浏览共用这个偏好。
- **常用搜索**　输入关键词，按需应用筛选，再点浏览工具栏的书签图标保存。下次点同一个图标即可调用或删除。搜索条件保存在当前设备，调用时沿用当前站点。
- **导入 Cookie**　在设置中选择「导入 Cookie」或「粘贴 Cookie」，直接粘贴整串内容。看到「已识别账号和登录密钥」后再确认保存。无需删除其他字段，请勿在截图或反馈中分享原文。
- **接着读**　在「阅读历史」找回上次的位置。要在其他设备续读，在各端设置中填写同一个 WebDAV 地址、账号和应用密码，首次连接会自动创建 `CatViewer` 文件夹。更换应用密码后更新登录信息即可。
- **同步范围**　按最近阅读时间合并进度。删除一条记录或清空历史也会同步。本地收藏和下载留在原设备。同步文件和自动生成的密钥保存在同一目录，请勿共享该目录。
- **云端收藏**　名称和作品归属由站点保存。右侧三横杠可拖动排序，使用同一站点账号和同一 WebDAV 目录即可同步顺序。多端同时调整时，以最后一次拖动的顺序为准，清空历史不影响排序。点「全部」或选择收藏夹筛选，桌面端点双箭头查看其余收藏夹。
- **图片画质**　标准画质使用站点按账号设置返回的图片。即使设置为 2560x，实际尺寸仍受图源限制。需要原始文件时，在设置里选择「优先原图」或「严格原图」。
- **离线读**　下载完成后，从「下载」打开。需要把画册带到其他阅读器时，可导出 CBZ 或 ZIP。
- **读本地文件**　Mac 上按 `⌘O`。Windows 上按 `Ctrl+O` 打开图片、CBZ 或 ZIP，按 `Ctrl+Shift+O` 打开图片文件夹。两端也可以直接拖入文件。

[Mac 快捷键和登录](macos/README.md#使用) · [Windows 快捷键](docs/windows.md#快捷键) · [Android 翻页和下载](android/README.md#阅读和下载) · [iPad 分屏与键盘](ios/README.md#阅读和下载)

## 从源码构建

四个客户端在同一仓库独立构建。Mac 和 iOS 共用 Swift 核心，Windows 和 Android 各自实现网络、存储与阅读逻辑。

| 平台 | 从哪里读代码 | 构建与测试 |
| --- | --- | --- |
| macOS | [SwiftUI 窗口与命令](macos/Sources/CatViewerApp.swift) → [应用状态](macos/Sources/MacModel.swift) → [阅读器](macos/Sources/Reader.swift) | [Xcode · 通用 DMG](macos/README.md#构建和测试) |
| Windows | [TypeScript 界面](src/main.ts) → [Tauri 调用](src/api.ts) → [Rust 命令](src-tauri/src/main.rs) | [Vite + Cargo · EXE](docs/windows.md#构建和测试) |
| Android | [Compose 入口](android/app/src/main/java/org/ehviewer/mobile/MainActivity.kt) → [ReaderViewModel](android/app/src/main/java/org/ehviewer/mobile/ReaderViewModel.kt) → [GalleryRepository](android/app/src/main/java/org/ehviewer/mobile/GalleryRepository.kt) | [Gradle · APK](android/README.md#构建和测试) |
| iOS / iPadOS | [SwiftUI 导航](ios/CatViewer/App/RootView.swift) → [应用状态](ios/CatViewer/App/AppState.swift) → [阅读器](ios/CatViewer/Features/Reader/ReaderView.swift) | [Xcode · iPhone 和 iPad](ios/README.md#构建和测试) |

**Apple 平台共享代码**位于 [ios/CatViewer/Core](ios/CatViewer/Core/)。排查请求可从 [NetworkClient](ios/CatViewer/Core/NetworkClient.swift) 和 [GalleryRepository](ios/CatViewer/Core/GalleryRepository.swift) 入手，排查书库落盘可看 [Stores](ios/CatViewer/Core/Stores.swift)。Mac 工程按相对路径引用这些文件，请同时保留 `macos/`、`ios/` 和 `shared/`。

历史测试记录 · [Mac 书库与保存耗时](docs/macos-2.1.24.md) · [Windows、Android 和 iOS 性能对照](docs/performance-2.1.16.md)

### 标签词库

四端使用 [EhTagTranslation/Database 贡献者提供的词库](https://github.com/EhTagTranslation/Database/releases/tag/v7.30610.1)。[离线数据](shared/tags/TagTranslations.json)保留标签和译名，统一检索键，去掉描述、外链和相同译名，按 [CC BY-NC-SA 3.0 中国大陆](https://creativecommons.org/licenses/by-nc-sa/3.0/cn/) 单独授权。下载对应版本的 `db.text.json.gz` 后可运行 `python shared/build_tags.py db.text.json.gz` 重新生成。

## English

CatViewer is an E-Hentai / ExHentai gallery reader with optional WebDAV sync for reading history and per-account favorite folder order, favorites, offline downloads and CBZ/ZIP export. Deleting or clearing history also syncs. Keep the WebDAV folder private as it contains both the encrypted records and their key. Windows and Mac also open local images, folders and CBZ/ZIP archives. The [screenshots](#界面预览) show the Mac app with sample artwork.

**Download** · [Mac DMG v3.1.17][mac] · [Windows x64 EXE][win] · [Android APK][android] · [iPhone / iPad IPA][ios]

The universal Mac build requires macOS 15 or later. It is locally signed and has not been notarized by Apple. Windows 10/11 requires WebView2. Android requires 8.0 or later. The iOS/iPadOS 17+ package is unsigned and requires signing before installation. See release notes and checksums for [Mac][mac-release] and [other platforms][release].

## License

Original code · [MITNC-1.0](LICENSE)

Tag data · [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database) under [CC BY-NC-SA 3.0 CN](https://creativecommons.org/licenses/by-nc-sa/3.0/cn/)

[release]: https://github.com/uncat2310/CatViewer/releases/tag/v3.1.17
[mac-release]: https://github.com/uncat2310/CatViewer/releases/tag/v3.1.17
[mac]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-macOS-Universal.dmg
[win]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-Desktop_3.1.17_x64_portable.exe
[android]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-Android_3.1.17.apk
[ios]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-iOS_3.1.17.ipa
