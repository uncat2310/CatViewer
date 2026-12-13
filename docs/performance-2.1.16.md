# CatViewer 2.1.16 性能验证

对照版本为 v2.1.15。使用本地合成数据，计时只覆盖表中所列操作。网络、服务器限流、设备解码和屏幕刷新都会影响实际体验。请勿把局部倍数当作整端加载或翻页提速。

| 平台与任务 | 旧版 | 新版 | 耗时比 |
| --- | ---: | ---: | ---: |
| Android · 5,000 条记录，同一本连续更新 200 次，最后读取完整 Map | 23.98 ms | 0.171 ms | 约 141 倍 |
| iOS · 20,000 条历史，同一本连续翻页 200 次的列表维护 | 120.73 ms | 0.318 ms | 约 379 倍 |
| iOS · 2,000 页全部已下载，检查缺页 | 17.15 ms | 3.05 ms | 约 5.6 倍 |
| Windows · 5,000 个缓存文件，确认 1 个预读目标已存在 | 2.002 ms | 0.0213 ms | 约 94 倍 |
| Windows · 同一目录检查 9 个预读目标 | 2.174 ms | 0.216 ms | 约 10 倍 |
| Windows · 5,000 个文件的缓存统计 | 104.60 ms | 1.95 ms | 约 54 倍 |
| Windows · 4 MiB 内存 ZIP 打包 | 7.37 ms | 0.253 ms | 约 29 倍 |

Windows 书库另测了 1 万条历史连续读取 120 页，每页 60 条，包含首次排序。三轮排序与切片耗时比分别为 112、91、118 倍。翻页间没有写入，历史或收藏发生变化时会重新排序。计时不含 DOM 渲染。

## 复测方法

- Android 使用 Windows 上的 JDK 17。设置环境变量 `CATVIEWER_BENCHMARK=1`，在 android 目录运行 `gradlew.bat :app:testDebugUnitTest --tests "*StorePerformanceTest.compareProgressPublication" --rerun-tasks`。同一进程内对照两种实现，预热 3 轮，取随后 9 轮中位数。另两次记录更新测试为 131 倍和 147 倍。计时不含写盘。
- iOS 在 Mac mini 上编译 Swift 核心逻辑，命令见 [Benchmarks/main.swift](../ios/Benchmarks/main.swift)。用同一份基准文件配合旧版本源文件及 `-D BASELINE` 运行对照。预热 1 轮，取 7 轮中位数，核对结果校验和。
- Windows 后端在 src-tauri 目录运行 `cargo test --locked --release offline_hot_paths -- --ignored --nocapture`。旧版使用同等数据对照旧的目录扫描、统计和 ZIP 方法。两版交替运行 3 轮，每轮预热 1 次后测 21 次，取各轮中位数的中位数。磁盘缓存状态会影响结果。
- 前端在仓库根目录使用 Node 24 运行 `node tests/library.bench.mjs` 和 `node --test tests/indexes.test.mjs`。每轮基准预热 3 次，取 9 次中位数。

## 重复代码统计

在仓库根目录执行 `python tools/duplicate_lines.py v2.1.15 v2.1.16`。按语言扫描 Kotlin、Swift、Rust、TypeScript 应用源码，排除独立测试文件、空行、常见注释和导入行。忽略行首尾空白，匹配连续 6 行且合计至少 100 个字符的完全相同片段。后续副本中重叠的行只计一次。

| 范围 | 旧版重复行 | 新版重复行 |
| --- | ---: | ---: |
| Android | 123 | 67 |
| iOS | 239 | 76 |
| Windows Rust | 60 | 30 |
| Windows TypeScript | 6 | 0 |
| 合计 | 428 | 173 |

按此口径减少 59.6%。此方法无法识别改过变量名的相似实现，也可能把相同样式的声明算作重复。总行数和所有语义冗余不能由此推算。

## 测试范围

Android 61 项 JVM 测试和两种构建的 Lint 通过。平板模拟器使用离线样书验证覆盖升级、双页、横竖屏、深色模式、大字号及冷启动恢复。iOS 通过 27 项 Mac Catalyst 宿主测试及 iPhoneOS arm64 Release 编译。Windows 通过 29 项 Rust 测试、Clippy、4 项前端测试、类型检查及便携版构建。使用模拟接口的 Chromium 测试覆盖了 2,000 页条漫远跳、缩放、末页定位和返回书库。4 项依赖实际网站的 Rust 测试没有运行。未在用户手机、iPad 或真实账号上测试。
