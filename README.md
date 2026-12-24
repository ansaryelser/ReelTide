<p align="center">
  <img src="docs/images/reeltide.png" width="76" alt="映潮图标">
</p>
<h1 align="center">映潮 ReelTide</h1>
<p align="center">用 Flutter 打造的 Windows 影视播放器。一次搜索多个订阅，选集、续播、看直播。</p>
<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="https://github.com/ansaryelser/ReelTide/releases/latest">下载 Windows x64 版</a> · <a href="CONTRIBUTING.md">参与贡献</a> · <a href="LICENSE">MIT</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/night.png">
  <img src="docs/images/home.png" alt="映潮首页，横幅推荐与按站点组织的片单">
</picture>

> 本页展示 `main` 开发版。已发布的 v0.2.2 尚不含新版界面和下列新增功能。试用开发版可登录 GitHub，在 [Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml?query=branch%3Amain) 中打开最近一次成功的主分支构建，下载 **Artifacts** 里的便携包。

## 开始使用

1. 完整解压 `ReelTide-Windows-x64.zip`，运行 `ReelTide.exe`。首次启动按提示下载并校验约 14 MB 的播放组件。
2. 在 **设置 → 配置源** 导入可信的 TVBox JSON 网址或本地文件。首次使用会加载[示例订阅](assets/public-sources.json)并访问第三方站点，可随时停用或删除。
3. 按 `Ctrl + K` 搜片名。可限定本站或同组，输入全拼和首字母也能查找本地建议。选集后按 `L` 打开侧栏，按 `F` 切换全屏。

## 开发版亮点

- **点播**　按作品合并分集。遇到断流先尝试重连，再找同一集的备用线路。支持锁线、片头片尾跳过、连播、字幕同步和弹幕。
- **直播**　导入 M3U 或分组 TXT，查看节目单、检测线路，在播放中换台。回看需要来源提供相应服务。
- **接入**　支持 XML / JSON、声明式规则、远程点播接口和授权个人媒体库。可按阶段体检，导出匿名报告。订阅中的代码不会自动运行。

[使用与快捷键](docs/usage.md) · [配置示例](docs/sources.md) · [可选配套工具](docs/devices.md) · [离线安装](docs/third-party.md)

## 界面预览

| 片库与榜单 | 聚合搜索 |
| :---: | :---: |
| [![按频道和评分浏览作品](docs/images/library.png)](docs/images/library.png) | [![跨站合并、筛选搜索结果](docs/images/search.png)](docs/images/search.png) |
| **选集与续播** | **内置播放器** |
| [![按集查看可用线路](docs/images/detail.png)](docs/images/detail.png) | [![播放中选择剧集和字幕](docs/images/player.png)](docs/images/player.png) |
| **直播与节目单** | **站点体检** |
| [![分组查看频道、节目与线路耗时](docs/images/live.png)](docs/images/live.png) | [![分阶段检查站点并重试](docs/images/audit.png)](docs/images/audit.png) |

Windows 实机截图使用虚构片名、原创插画和本地演示视频。映潮不托管媒体，请仅访问、保存或投送有权使用的内容。

## 数据与开发

默认数据文件 `data/tvbox.json` 包含历史、订阅和可能的明文凭据。升级前请备份，切勿分享。AI 看点和在线字幕、弹幕匹配按需发送相应资料。

在 Windows 上安装 [Flutter](https://docs.flutter.dev/platform-integration/windows/setup) 和 Visual Studio 的「使用 C++ 的桌面开发」工作负载后运行以下命令。已用 Flutter 3.41.7 验证。

```powershell
flutter pub get
flutter run -d windows
```

[![Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml) · [构建与测试](docs/development.md) · [发布流程](docs/releasing.md) · [第三方组件](docs/third-party.md)

## 致谢与许可

映潮是基于 [hgtuj5688/tvbox-desktop](https://github.com/hgtuj5688/tvbox-desktop) 的独立 Flutter 重写，沿用上游的订阅样例并保留版权声明。项目源码按 [MIT 许可证](LICENSE) 发布。
