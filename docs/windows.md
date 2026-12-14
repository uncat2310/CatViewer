# CatViewer for Windows

**[下载 v3.1.2 便携版 EXE](https://github.com/uncat2310/CatViewer/releases/download/v3.1.2/CatViewer-Desktop_3.1.2_x64_portable.exe)** · [查看界面](../README.md#界面预览) · [全部平台](../README.md#下载与安装)

## 安装和更新

1. 在 Windows 10 或 11 的 x64 电脑上下载 `CatViewer-Desktop_3.1.2_x64_portable.exe`。
2. 将文件放到自己有写入权限的固定文件夹，双击运行。若系统缺少 WebView2，请安装 [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)。
3. 在「设置 → 软件更新」中选择「检查更新」。有新版时，点击「立即更新并重启」。手动升级时请先退出旧版，替换原文件，并检查快捷方式是否仍指向新版。

[发布说明与 SHA-256](https://github.com/uncat2310/CatViewer/releases/tag/v3.1.2)

## 快捷键

| 按键 | 操作 |
| --- | --- |
| `Ctrl+K` 或 `Ctrl+F` | 在书库或浏览页聚焦搜索框 |
| `Ctrl+B` | 显示或隐藏侧栏 |
| `Ctrl+,` | 打开设置 |
| `←` / `→` | 按阅读方向翻页 |
| `Home` / `End` | 跳到首页或末页 |
| `F` / `H` | 切换全屏或隐藏阅读控件。右下角页码始终可点击，输入目标页后按回车跳转。 |
| `Esc` | 退出全屏，再按一次离开阅读器 |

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
