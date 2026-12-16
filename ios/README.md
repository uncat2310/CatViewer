# CatViewer for iPhone and iPad

**[下载 v3.1.10 通用 IPA](https://github.com/uncat2310/CatViewer/releases/download/v3.1.10/CatViewer-iOS_3.1.10.ipa)** · [全部平台](../README.md#下载与安装) · [English](#english)

## 安装和更新

iPhone 和 iPad 共用 `CatViewer-iOS_3.1.10.ipa`，需要 iOS 或 iPadOS 17 及以上。

**GitHub 提供的是未签名 IPA，下载后需自行签名安装。** 如果你使用 Xcode，也可以按下方步骤从源码运行到自己的设备。

在「设置 → 软件更新」中检查版本。发现新版后，前往 [GitHub 发布页](https://github.com/uncat2310/CatViewer/releases/tag/v3.1.10) 下载 IPA，按原来的签名方式安装。Mac 请使用[原生 macOS 版](../macos/README.md)。

## 阅读和下载

- **iPhone**　在底部标签间切换，搜索画廊，在详情页点选预览图开始阅读。
- **iPad**　支持侧栏、分屏和外接键盘。使用方向键或空格翻页，按 `H` 切换阅读控件。
- **阅读**　可切换单页、从右向左双页、从左向右双页和条漫滚动。双指缩放，双击放大或还原。
- **离线**　可暂停并继续下载、限制为仅 Wi-Fi 下载，或把画廊导出为 CBZ 和 ZIP。会话保存在系统钥匙串。

## 构建和测试

使用 macOS 和 Xcode 16 或更高版本。打开 [CatViewer.xcodeproj](CatViewer.xcodeproj/)，选择 CatViewer 方案。真机运行时，在 Signing & Capabilities 中选择自己的开发团队。模拟器测试请将示例设备名换成已安装的机型。

```sh
cd ios
xcodebuild test -project CatViewer.xcodeproj -scheme CatViewer \
  -destination 'platform=iOS Simulator,name=iPhone 16'
xcodebuild build -project CatViewer.xcodeproj -scheme CatViewer \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO
```

第二条构建命令生成未签名的 `DerivedData/Build/Products/Release-iphoneos/CatViewer.app`。打包 IPA 时，压缩包内应为 `Payload/CatViewer.app`。

## 代码导航

- [RootView](CatViewer/App/RootView.swift) 负责设备布局和导航，[AppState](CatViewer/App/AppState.swift) 协调账号、书库和阅读状态。
- [ReaderView](CatViewer/Features/Reader/ReaderView.swift) 处理阅读界面，[ReaderPageWindow](CatViewer/Features/Reader/ReaderPageWindow.swift) 管理当前页附近的页面。
- [Core](CatViewer/Core/) 里的网络、解析、缓存和存储代码也被 Mac 工程引用。iOS 下载调度见 [DownloadManager](CatViewer/Core/DownloadManager.swift)，更新检查见 [AppUpdater](CatViewer/Core/AppUpdater.swift)。
- 核心逻辑的单元测试位于 [CatViewerTests](CatViewerTests/)。

## English

[Download the universal IPA](https://github.com/uncat2310/CatViewer/releases/download/v3.1.10/CatViewer-iOS_3.1.10.ipa) for iOS and iPadOS 17 or later. **The IPA is unsigned.** Sign it before installation or select your development team in Xcode and run the project on your device.

The SwiftUI client supports single pages, two-page spreads in either direction, vertical scrolling, offline reading and CBZ/ZIP export. The iPad layout supports split view and keyboard controls. [Build and test instructions](#构建和测试)
