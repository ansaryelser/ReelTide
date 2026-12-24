# 更新记录 / Changelog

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
