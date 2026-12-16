# CatViewer for macOS · 3.1.14

**[下载 v3.1.14 通用 DMG](https://github.com/uncat2310/CatViewer/releases/download/v3.1.14/CatViewer-macOS-Universal.dmg)** · [全部平台](../README.md#下载与安装) · [界面预览](../README.md#界面预览) · [构建和测试](#构建和测试)

## 安装和更新

适用于 macOS 15 及以上，Apple 芯片和 Intel 使用同一个安装包。

1. 如有旧版正在运行，先按 `⌘Q` 退出。
2. 打开 DMG，把 CatViewer 拖到「应用程序」。手动升级时选择「替换」。
3. 推出安装磁盘，从「应用程序」打开 CatViewer。按 `⌘O` 可直接打开本地画册。

**首次打开**　Mac 版使用本地签名，未经 Apple 公证。如果系统提示无法验证开发者，请核对[发布来源和 SHA-256](https://github.com/uncat2310/CatViewer/releases/tag/v3.1.14)。确认文件可信且完整后，可按 [Apple 指引](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中选择「仍要打开」。如果系统提示文件已损坏、包含恶意软件或会损害电脑，请停止安装。

**升级旧版**　2.1.24 及更早版本需按上面的步骤手动替换一次。从 2.1.25 开始，在「设置 → 通用」中开启「启动时检查更新」，或从 CatViewer 菜单选择「检查更新」。看到新版本后，先完成手头的操作，再点「安装更新」。应用会下载并验证安装包，退出、原位替换并重新启动。选择「稍后提醒我」可以继续阅读。

请从本机的「应用程序」文件夹启动，不要直接在 DMG 或 iCloud 同步目录内运行。如果桌面由 iCloud 同步，请把应用本体移到「应用程序」，在桌面放置替身。若更新后仍显示旧版本，请退出旧副本，从「应用程序」打开并选择「检查更新」。

从可写的外置 APFS 盘运行时，更新会替换当前打开的副本。安装期间请保持磁盘连接，系统询问时允许 CatViewer 访问可移动宗卷。

更新使用系统网络访问 GitHub 上的签名清单和安装包。若网络不可用，可稍后重试，或从「所有版本」下载 DMG。

## 使用

### 浏览与分页

- macOS 27 及以上在侧栏顶部切换表站和里站，macOS 26 在窗口工具栏切换。打开排行榜后，在工具栏中间选择榜单周期。可点按选择，也可按住当前项左右拖动，松手后切换。切换站点保留本地书库的当前页和详情。
- macOS 15 在侧栏顶部切换站点，在排行榜上方选择周期。
- 点击画廊底部的页码可跳页或切换浏览方式。连续滚动时，向上箭头可返回首页顶部。传统分页时，页码两旁的单箭头前后翻页，双箭头跳到首页或末页。阅读器底部的滑块可在松手时直接定位。
- 站点和榜单周期使用系统分段选择器。「通用」中的外观、画廊布局和浏览方式使用与「阅读」一致的弹出菜单。macOS 26 及以上的悬浮工具使用系统 Liquid Glass，较早系统使用标准材质和按钮。

### 本地文件与阅读窗口

- 在访达中用 CatViewer 打开文件，或把图片、文件夹、CBZ、ZIP 拖到书库。文件夹按自然顺序读取当前层图片，压缩包按需读取内含图片。支持标准 ZIP 的 Store 与 Deflate，不支持加密、分卷、ZIP64，压缩包内单页最大 64 MiB。
- 「最近打开」使用系统最近文稿列表。文件续读按路径记录，移动或更名后视为新文稿。「阅读历史」用于在线画廊和离线下载。
- 在侧边栏选择在线频道。回车提交搜索词或画廊链接。单击打开右侧详情，双击阅读，右键可收藏、下载或分享。标签和评论标题整行可展开，点击预览图可从该页开始。阅读窗口可以并排、平铺或全屏显示。
- 每个阅读窗口有独立的缩放、阅读模式和当前页。双击画面中央或捏合即可缩放。在「适应屏幕」或「适应宽度」且缩放为 100% 时，单页和双页支持鼠标横拖和触控板双指左右滑动。适屏时可以用滚轮翻页，适宽时保留纵向滚动。放大后可滚动查看图片细节。翻页遵循阅读方向和系统的「减少动态效果」设置。
- 在「阅读」中可选平移、覆盖、仿真或无动画。仿真使用系统 Core Image 卷页和 Metal 显示，按住可观察纸背，向起点拖回可取消。平移和覆盖沿图片边缘衔接。无动画或开启减少动态效果时，松手才切页。相邻页尚未解码时优先加载内容，不播放空白页动画。
- 顶部工具栏提供复制、保存和缩略图。底部页码可点击跳转，旁边的「…」可分享当前页、添加到“照片”或换线重载。翻页效果可在「阅读」设置中调整。隐藏工具栏后，右下角仍可点页码跳转。隐藏工具栏后，点画面中央、按 Esc 或将指针移到阅读区上沿即可恢复。

### 书库与离线下载

- 「通用」中可选网格或列表、连续滚动或分页。在线跳页通过站点提供的游标逐页定位，单次最多跨越 25 个未访问的页面。标签或上传者搜索后可返回之前的位置。
- 书库记住最近使用的阅读历史、本地收藏或云端收藏。云端收藏支持收藏夹、排序、搜索、移动、备注和移除。保存后会重新核对服务器状态。账号设置提供图片配额查询，站点提供重置价格时会显示重置按钮并在确认后重新核价。
- 逐页下载支持暂停、续传、限网和速度显示。可在重启后继续未完成的任务，下载完成后可离线阅读或导出 CBZ 和 ZIP。
- 在详情或右键菜单中选择「官方归档」查询价格，确认后才提交。取得下载地址后交由 macOS 后台传输，使用系统网络。可在「下载」中打开、另存、分享或在访达中显示归档。取消已提交的任务不保证退还站点费用。
- 在云端收藏栏点双箭头查看剩余收藏夹，点铅笔选择要重命名的收藏夹。也可以右键点收藏夹直接改名。
- 「通用」和应用菜单都可检查更新。发现新版时，更新窗口会列出主要改动。只提示本仓库正式发布的 macOS 二进制包，不会将 iOS 安装包、源码或其他平台的更新当作 Mac 版。

## WebDAV 自动同步

在「设置 → 同步」连接 WebDAV。支持安全隔区的 Mac 会用本机密钥加密保存同步配置。升级时，系统可能要求授权读取一次旧配置。取消后不会在后台反复提示，重新打开同步设置即可重试。未配备安全隔区的 Mac 继续使用登录钥匙串。

自动同步会合并短时间内的重复唤醒，翻页、删除和收藏夹排序仍会触发同步。断开后本机不再自动连接，云端数据保留。

## 登录

未登录时，点侧边栏底部的「登录账号」、首页的「登录账号」、「云端收藏」或「关注」即可登录。也可按 ⌘, 打开「账号」设置。在同一窗口完成站点要求的人机验证和账号登录。验证过程中可等待或手动重新载入，应用不会循环刷新。若页面无法载入，请检查「网络与缓存」中的代理。登录和阅读使用相同的网络设置。

- 阅读器使用自己的 WebKit 登录窗口。登录完成后，通过原生网络请求验证表站云端收藏。将会话加密保存至本机后，登录窗口自动关闭并清理临时网页数据。里站权限在后台独立检查。重启后会恢复会话，第一次访问里站时复核权限，通行证失效时尝试续签一次。
- 日常阅读、云端收藏、关注、原图和逐页下载均由阅读器直接请求。不需要外部浏览器常驻、自动化权限或手动复制 Cookie。旧版仅连接浏览器的用户需在新版登录一次。从 2.1.20 或 2.1.21 升级可点「恢复旧版登录」手动读一次旧会话，macOS 可能要求授权。也可直接点「登录」重新进行站点登录。
- 有安全隔区的 Mac 将会话加密保存在应用沙盒内，密钥由本机安全隔区保护。启动时不访问旧版钥匙串，验证同一会话不会重复写入。没有安全隔区的 Intel Mac 使用独立的系统钥匙串项目，升级后可手动恢复。
- 里站权限由站点决定。里站未授权时仍可用表站。站点撤销登录、会话过期或更换账号时，可在「账号」中重新登录。主动退出会删除当前版本的本机会话、暂停下载并清理在线缓存，保留已下载文件和本地书库。旧版钥匙串项目保留供旧版本使用，新版退出后不会自动将其载入。

| 快捷键 | 功能 |
| --- | --- |
| ⌘O / ⌘1 / ⌘, | 打开文稿 / 显示书库 / 设置 |
| ← → / 空格 | 按阅读方向翻页 / 下一页 |
| Page Up / Page Down / Home / End | 上一页 / 下一页 / 第一页 / 最后一页 |
| ⌘2 / ⌘G | 缩略图栏 / 前往页码 |
| ⌘= / ⌘− / ⌘0 | 放大 / 缩小 / 适合窗口 |
| R / ⌘R | 换线重载当前页或双页 |
| ⇧⌘C / ⌘S | 复制当前页 / 存储当前页 |
| ⇧⌘H / H | 显示或隐藏工具栏 |
| Esc | 恢复隐藏的工具栏 |

## 构建和测试

独立的 SwiftUI + AppKit 应用，最低支持 macOS 15。通过 Xcode 工程直接引用同仓 iOS 端的模型、协议解析、缓存、预读、书库和 ZIP 写入器。Xcode 通过 Swift Package Manager 解析 Sparkle 2.11.0。应用使用独立标识符 `org.ehviewer.macos` 和 macOS 沙盒。

- [CatViewerApp](Sources/CatViewerApp.swift) 管理窗口和菜单，[MacModel](Sources/MacModel.swift) 管理应用状态。
- [Catalog](Sources/Catalog.swift) 与 [GlassControls](Sources/GlassControls.swift) 负责书库和分页。[Reader](Sources/Reader.swift) 与 [LocalBook](Sources/LocalBook.swift) 处理阅读及本地文件。
- [Downloads](Sources/Downloads.swift) 调度离线任务，[Updates](Sources/Updates.swift) 接入 Sparkle。回归测试位于 [Tests](Tests/)。

保留 `macos/`、`ios/` 与 `shared/` 的相对位置，在 Xcode 26 或更新版本中打开 `macos/CatViewer.xcodeproj`，选择 CatViewer 和 My Mac。也可以在仓库根目录执行以下命令。

```sh
xcodebuild -project macos/CatViewer.xcodeproj -scheme CatViewer \
  -destination 'platform=macOS' -configuration Debug test
xcodebuild -project macos/CatViewer.xcodeproj -scheme CatViewer \
  -destination 'generic/platform=macOS' -configuration Release \
  -derivedDataPath macos/DerivedData 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
xcrun swift-format lint --strict -r \
  --configuration '{"indentation":{"spaces":4},"lineLength":120}' macos/Sources macos/Tests
bash macos/Scripts/build-dmg.sh macos/DerivedData/Build/Products/Release/CatViewer.app CatViewer-macOS-Universal.dmg
```

Release 产物位于 `macos/DerivedData/Build/Products/Release/CatViewer.app`。默认使用本机临时签名。构建 DMG 会校验应用签名、安装指引和只读挂载后的文件内容。此流程不包含 Developer ID 签名或 Apple 公证。

## 发布 Mac 更新

1. 同时递增 Xcode 中的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`。构建通用版，运行测试，并按上面的步骤生成 DMG。
2. 用三四条短句概括新增功能和修复，每条只写一个变化。将说明写入 `docs/releases/<版本号>.md`（如 `docs/releases/3.1.14.md`）。签名脚本按 DMG 的版本号读取该文件，也可用第二个参数指定文件。GitHub Release 使用同一份正文，安装包校验值可另附在末尾的 `<details>` 中。

3. 从 [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0) 获取发布工具，在持有原始更新密钥的 Mac 上执行以下命令。脚本会只读挂载 DMG、核对应用标识和公钥，并为安装包与清单分别签名和验签。

   ```sh
   export SPARKLE_BIN="/path/to/Sparkle/bin"
   bash macos/Scripts/sign-update.sh CatViewer-macOS-Universal.dmg
   ```

4. 提交生成的 `macos/appcast.xml`，保留原始字节。先推送对应的版本标签并在 GitHub Release 上传同一份 DMG，确认下载校验值一致后再将清单推送到 `main`。只上传安装包不会通知已接入 Sparkle 的客户端。

5. 仅更新 Mac 时，保留跨平台 Latest 标签，避免 Android 和 iOS 按标签误报更新。同步修改仓库首页、Latest 标题和正文顶部的四端下载链接，Mac 直链指向新版发布页下的 DMG。将同一文件以 `CatViewer-Mac_<版本号>_Universal.dmg` 附加到 Latest，标明推荐版本。旧包改标为历史版，保留原文件名和校验值。发布后检查四端直链，并核对两个新版 DMG 的 SHA-256 一致。

更新密钥保存在发布机钥匙串的 `org.ehviewer.macos` 账户中。妥善保管并安全备份，切勿提交私钥。已安装的客户端只信任内置公钥对应的签名。
