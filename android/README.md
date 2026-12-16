# CatViewer for Android

**[下载 v3.1.16 APK](https://github.com/uncat2310/CatViewer/releases/download/v3.1.16/CatViewer-Android_3.1.16.apk)** · [全部平台](../README.md#下载与安装) · [English](#english)

## 安装和更新

1. 在 Android 8.0 及以上的手机或平板上下载 `CatViewer-Android_3.1.16.apk`。
2. 打开下载完成的 APK，核对应用名称和[发布来源](https://github.com/uncat2310/CatViewer/releases/tag/v3.1.16)，按系统提示安装。
3. 发现新版后，设置入口会显示蓝点。在「设置 → 软件更新」查看更新内容，下载后由系统安装器提示确认。

v3.1.16 沿用 v2.1.16 的签名证书。若系统提示签名冲突，请先确认原版本来源。卸载可能删除本地书库和下载记录。

## 账号和画质

在「设置 → 导入 Cookie」粘贴 `ipb_member_id=12345; ipb_pass_hash=你的密钥`，请将示例换成自己的完整值。也可分行填写或保留 `Cookie:` 前缀。访问里站时可一并附上 `igneous` 和 `sk`。不要在 Issue、截图或聊天中发送登录信息。

「标准画质」使用站点返回的图片。实际分辨率受账号设置和图源影响。更改设置后，可用一张未缓存的图片检查效果。

## 阅读和下载

- **浏览**　按标题或标签搜索，按分类和语言筛选。网格和详情页可使用已有缓存，并在后台刷新。
- **阅读**　点按左右边缘或使用音量键翻页。阅读页支持横竖屏、双页与条漫滚动。
- **下载**　任务可在后台继续，可限制为仅 Wi-Fi 下载。默认预读 12 页，标准画质默认并行下载 6 页。优先原图和严格原图的并发上限更低。
- **收藏与导出**　本地收藏和历史保存在设备中。登录后可管理站点云端收藏夹，查看图片配额。已下载的画廊可导出为 CBZ 或 ZIP。

## 构建和测试

准备 JDK 17 和 Android SDK 36。可用 Android Studio 打开 `android/`，或在仓库根目录运行以下命令。

```powershell
cd android
.\gradlew.bat :app:testDebugUnitTest :app:testReleaseUnitTest :app:lintDebug :app:lintRelease :app:assembleRelease
```

macOS / Linux 在 `android/` 下将 `.\gradlew.bat` 换成 `sh ./gradlew`。Release 默认启用 R8 压缩和资源裁剪，产物为 `app/build/outputs/apk/release/app-release-unsigned.apk`。自行构建的 APK 需签名后安装。

## 代码导航

- [MainActivity](app/src/main/java/org/ehviewer/mobile/MainActivity.kt) 与 [ReaderViewModel](app/src/main/java/org/ehviewer/mobile/ReaderViewModel.kt) 连接 Compose 页面和应用状态。阅读交互见 [ReaderScreen](app/src/main/java/org/ehviewer/mobile/ReaderScreen.kt) 和 [ReaderPageWindow](app/src/main/java/org/ehviewer/mobile/ReaderPageWindow.kt)。
- [Network](app/src/main/java/org/ehviewer/mobile/Network.kt) 和 [GalleryRepository](app/src/main/java/org/ehviewer/mobile/GalleryRepository.kt) 处理请求与数据获取，[HtmlParser](app/src/main/java/org/ehviewer/mobile/HtmlParser.kt) 负责解析。界面图片使用 Coil。
- [Stores](app/src/main/java/org/ehviewer/mobile/Stores.kt) 负责本地持久化，登录会话通过 Android Keystore 保护。[ReaderApplication](app/src/main/java/org/ehviewer/mobile/ReaderApplication.kt) 中的 `DownloadWorker` 通过 WorkManager 执行后台下载。
- [AppUpdater](app/src/main/java/org/ehviewer/mobile/AppUpdater.kt) 检查 GitHub Latest 并选择 APK。测试在 [app/src/test](app/src/test/)。

## English

[Download the Android APK](https://github.com/uncat2310/CatViewer/releases/download/v3.1.16/CatViewer-Android_3.1.16.apk) for Android 8.0 or later. Open it on your device and confirm installation. Use **Settings → Software Update** to check for updates. The Kotlin and Jetpack Compose app supports volume-key page turns, background downloads, local and cloud favorites, and CBZ/ZIP export.

Build with JDK 17 and Android SDK 36 using the [Gradle tasks above](#构建和测试). Sign your own release APK before installing it. [GPL-3.0-only](https://www.gnu.org/licenses/gpl-3.0.html)
