# CatViewer for Windows

**[下载 v3.1.11 便携版 EXE](https://github.com/uncat2310/CatViewer/releases/download/v3.1.11/CatViewer-Desktop_3.1.11_x64_portable.exe)** · [查看界面](../README.md#界面预览) · [全部平台](../README.md#下载与安装)

## 安装和更新

1. 在 Windows 10 或 11 的 x64 电脑上下载 `CatViewer-Desktop_3.1.11_x64_portable.exe`。
2. 将文件放到自己有写入权限的固定文件夹，双击运行。若系统缺少 WebView2，请安装 [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)。
3. 发现新版后，设置按钮会显示蓝点。打开「设置 → 软件更新」可查看更新内容，点击「立即更新并重启」。手动升级时请先退出旧版，替换原文件，并检查快捷方式是否仍指向新版。

[发布说明与 SHA-256](https://github.com/uncat2310/CatViewer/releases/tag/v3.1.11)

设置修改后自动保存。使用「标准画质」时，新加载的页面跟随站点账号的图片宽度。已缓存的页面和离线下载会保留原有尺寸。

## 本地阅读

点击左上角的文件夹图标，可以选择文件、打开文件夹或继续最近读过的画册。也可将文件拖入窗口，或在资源管理器用「打开方式」选择 CatViewer。程序不会改动默认文件关联。

文件夹只读取当前层图片，按文件名自然排序。CBZ 和 ZIP 可以包含子目录，按页读取，无需整包解压。支持常规 Store 和 Deflate，单页压缩前后均限 64 MiB。加密包、分卷包和 ZIP64 不支持。部分图片格式需要系统提供解码器。

在阅读器顶部的「翻页」菜单选择平移、覆盖、仿真或无动画。用顶部的 − 和 ＋ 调整缩放，点百分比可拖动滑杆或还原到 100%。右下角显示当前页，点击可跳页。进度条旁的「已缓存」表示已预加载的页数。按住鼠标左键横向拖动可预览相邻页面，松手完成翻页，向回拖可取消。双击画面中部可在放大和还原之间切换，放大后按住鼠标左键拖动画面。条漫使用连续滚动。启用系统的减少动态效果时会跳过翻页动画。

## 快捷键

| 按键 | 操作 |
| --- | --- |
| `Ctrl+K` 或 `Ctrl+F` | 在书库或浏览页聚焦搜索框 |
| `Ctrl+O` / `Ctrl+Shift+O` | 打开图片或压缩包 / 打开图片文件夹 |
| `Ctrl+滚轮` / `Ctrl++` / `Ctrl+-` | 按鼠标位置缩放 / 放大 / 缩小，范围 35%–600% |
| `Ctrl+0` | 还原到当前适配方式的 100% |
| `Ctrl+B` | 显示或隐藏侧栏 |
| `Ctrl+,` | 打开设置 |
| `←` / `→` | 按阅读方向翻页 |
| `Home` / `End` | 跳到首页或末页 |
| `Ctrl+2` | 打开阅读器右侧的缩略图导航。没有缩略图时显示页码网格。 |
| `Ctrl+G` | 输入目标页码，回车跳转，按 Esc 取消 |
| `F` / `H` | 切换全屏或隐藏阅读控件。右下角页码始终可点击，输入目标页后按回车跳转。 |
| `Esc` | 先关闭浮层或恢复隐藏的控件，再退出全屏或离开阅读器 |

阅读器沿用主窗口的浅色、深色或跟随系统设置。右上角的主题按钮可直接切换全局外观，图片本身保持原色。

## 构建和测试

在 Windows 上准备 Node.js 22.18+、Rust Stable MSVC 工具链、Visual Studio C++ 构建工具和 WebView2。以下 PowerShell 命令从仓库根目录运行。前端测试直接导入 TypeScript 文件。

```powershell
npm ci
npm run build
node --test tests/*.test.mjs
cargo clippy --locked --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path src-tauri/Cargo.toml
cargo build --locked --manifest-path src-tauri/Cargo.toml --release --features custom-protocol
```

便携版产物为 `src-tauri/target/release/catviewer-desktop.exe`。开发时可运行 `npm run tauri dev`。

## 代码导航

- [main.ts](../src/main.ts) 处理界面渲染和键盘事件。[indexes.ts](../src/indexes.ts) 维护书库和下载索引，对应[索引测试](../tests/indexes.test.mjs)。
- [api.ts](../src/api.ts) 通过 Tauri 调用 [Rust 命令](../src-tauri/src/main.rs)。排查请求和解析时，可沿着 [net.rs](../src-tauri/src/net.rs) 和 [gallery.rs](../src-tauri/src/gallery.rs) 查找。
- [library.rs](../src-tauri/src/library.rs) 管理书库，[cache.rs](../src-tauri/src/cache.rs) 处理缓存，[export.rs](../src-tauri/src/export.rs) 负责导出。
- [updater.rs](../src-tauri/src/updater.rs) 从 GitHub Latest 选择 Windows 安装包。相关用例见 [tests.rs](../src-tauri/src/tests.rs)。
