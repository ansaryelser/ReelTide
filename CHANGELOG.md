# 更新记录 / Changelog

## 0.3.0

- Windows x64 便携包内置 libmpv 和 ANGLE。首次启动无需额外下载播放组件。发布页另附播放库对应源码，包内保留许可与构建信息。
- 增加浅色、深色和系统主题，更新首页、片库、个人榜单、拼音建议、分组搜索和聚合选集。
- 按作品和集号恢复点播，增加手动锁线、可选画面对齐、连播预解析、片头片尾和倍速调节。
- 增加播放侧栏、全屏与置顶小窗、音轨和画质选择、字幕同步、弹幕、离线文件和 DLNA 投屏。
- 支持多仓、个人媒体库、远程服务、声明式规则，以及手动授权的独立配套工具。直播增加本地与粘贴导入、节目单、回看和静音预览。
- 增加可取消的同步和分阶段体检，改进请求隔离、敏感信息保护和大列表筛选。便携包包含离线指南和示例。

The Windows x64 ZIP now includes libmpv and ANGLE for offline player startup. Library notices and build information are included, with corresponding source available separately on the release page.

The new library and personal lists support grouped search, pinyin suggestions and episode matching across sources. Playback adds same-episode recovery, optional timeline alignment, prefetching, a collapsible panel, a floating window, subtitles, timed comments, local saving and DLNA controls. Live TV adds guide imports, catch-up and muted previews. Additional source adapters, an optional paired companion, cancellable synchronization and per-stage diagnostics are covered in the [usage guide](docs/usage.md#english).

## 0.2.2

- 修复部分 Windows 环境中首次下载后解压失败的问题，支持在系统工具失败时调用已安装的 7-Zip。
- 应用右上角的版本号改为读取 Windows 构建信息，打包时检查它是否与 `pubspec.yaml` 一致。
- Windows CI 自动检查 PR、编译便携包并校验播放组件。正式版本标签通过检查后自动发布 ZIP 和 SHA-256 文件。
- 新增中英文贡献指南、PR 模板和发布说明。

First-run setup now handles non-ASCII paths and can use an existing 7-Zip installation if Windows cannot unpack the runtime. The app displays its Windows build version. CI checks pull requests, validates the portable package and playback libraries, and publishes a ZIP and checksum for validated version tags. Contributors can use the new bilingual guide and PR template.

## 0.2.1

- 映潮首次独立发布。支持跨站搜索、分类浏览、选集续播、直播线路检测和本地收藏。
- 提供 Windows x64 便携包。首次启动经确认后下载并验证 libmpv 和 ANGLE。

The first independent ReelTide release includes multi-source search, browsing, episode resume, live stream checks and local favorites. The Windows x64 package verifies libmpv and ANGLE during first-run setup.
