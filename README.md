<p align="center">
  <img src="docs/images/reeltide.png" width="76" alt="映潮图标">
</p>
<h1 align="center">映潮 ReelTide</h1>
<p align="center">用 Flutter 打造的 Windows 影视播放器。一次搜索多个订阅，选集、续播、看直播。</p>
<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="https://github.com/ansaryelser/ReelTide/releases/latest">下载 Windows x64 版</a> · <a href="CONTRIBUTING.md">参与贡献</a> · <a href="LICENSE">MIT</a>
</p>

![映潮首页，按订阅栏目浏览影片和剧集](docs/images/home.png)

## 开始使用

1. 下载 `ReelTide-Windows-x64.zip`，完整解压到可写目录，运行 `ReelTide.exe`。首次启动按提示下载并校验播放组件，约 14 MB。
2. 在 **设置 → 配置源** 添加可信的 TVBox JSON 订阅地址或本地文件。首次使用会自动加载[示例订阅](assets/public-sources.json)并访问第三方站点，可随时停用或删除。
3. 按 `Ctrl + K` 搜索片名。打开合并后的结果可切换站点、线路和剧集。播放时按空格暂停，按 `F` 切换全屏。

支持苹果 CMS 的 JSON / XML 接口、基础 CSS 规则和 M3U / TXT 直播列表，不执行 Android 爬虫 JAR 或复杂网页脚本。

## 界面预览

| 聚合搜索 | 选集与续播 |
| :---: | :---: |
| [![合并多个站点的搜索结果](docs/images/search.png)](docs/images/search.png) | [![切换站点、选择线路和剧集](docs/images/detail.png)](docs/images/detail.png) |
| **内置播放器** | **直播分组与线路检测** |
| [![播放中切换线路、剧集和倍速](docs/images/player.png)](docs/images/player.png) | [![筛选频道、收藏与检测线路](docs/images/live.png)](docs/images/live.png) |

截图来自 Windows 实机，使用虚构片名、原创插画和本地演示视频。映潮不托管媒体，第三方内容与可用性由来源决定，请仅访问有权使用的内容。

## 数据与开发

订阅、收藏和进度默认存放在 `data/tvbox.json`。可选的 AI 看点仅在点击时发送片名和简介，API 密钥以明文保存在本地。升级前请备份该文件，切勿公开分享。

在 Windows 上安装 [Flutter](https://docs.flutter.dev/platform-integration/windows/setup) 和 Visual Studio 的「使用 C++ 的桌面开发」工作负载后运行以下命令。已用 Flutter 3.41.7 验证。

```powershell
flutter pub get
flutter run -d windows
```

[![Windows CI](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/ansaryelser/ReelTide/actions/workflows/windows.yml) · [构建与测试](docs/development.md) · [发布流程](docs/releasing.md) · [第三方组件](docs/third-party.md)

## 致谢与许可

映潮是基于 [hgtuj5688/tvbox-desktop](https://github.com/hgtuj5688/tvbox-desktop) 的独立 Flutter 重写，沿用上游的订阅样例并保留版权声明。项目源码按 [MIT 许可证](LICENSE) 发布。
