# CatViewer

E-Hentai / ExHentai 画廊阅读器。支持搜索、收藏、离线下载、CBZ 或 ZIP 导出，也可以通过 WebDAV 在不同设备间同步阅读进度。

## 安装

| 平台 | 下载与安装 |
| --- | --- |
| macOS 15 及以上 | [通用 DMG][mac]，拖入「应用程序」。该版本未经 Apple 公证，请先阅读[安装说明](macos/README.md#安装和更新)。 |
| Windows 10 / 11 x64 | [便携 EXE][win]，双击运行，需要 [WebView2](docs/windows.md#安装和更新)。 |
| Android 8.0 及以上 | [安装 APK][android]，支持手机和平板。 |
| iOS / iPadOS 17 及以上 | [下载 IPA][ios]，需[自行签名](ios/README.md#安装和更新)。 |

[3.1.17 版本说明和校验值][release] · [所有版本](https://github.com/uncat2310/CatViewer/releases)

## 使用

- 在书库搜索画廊，打开后选择单页、双页或连续滚动。下载完成后可离线阅读。
- 跨设备续读时，在各端填写同一 WebDAV 目录和账号。清空阅读历史也会同步，本地收藏和下载保留在原设备。
- 同步目录包含密钥，请勿共享。

[各平台使用指南 / English](https://github.com/uncat2310/CatViewer/blob/52f6b35d84577fed91aca052201e7dc9eb8aa8c4/README.md) · [原创代码许可](LICENSE)

标签译名来自 [EhTagTranslation/Database](https://github.com/EhTagTranslation/Database/releases/tag/v7.30610.1)，已统一检索键并精简字段，按 [CC BY-NC-SA 3.0 中国大陆](https://creativecommons.org/licenses/by-nc-sa/3.0/cn/) 单独授权。

[release]: https://github.com/uncat2310/CatViewer/releases/tag/v3.1.17
[mac]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-macOS-Universal.dmg
[win]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-Desktop_3.1.17_x64_portable.exe
[android]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-Android_3.1.17.apk
[ios]: https://github.com/uncat2310/CatViewer/releases/download/v3.1.17/CatViewer-iOS_3.1.17.ipa
