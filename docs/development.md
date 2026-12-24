# 开发与测试 / Development

在 Windows x64 安装 Flutter、Visual Studio 的 C++ 桌面工作负载和 Windows SDK。将 Flutter 的 `bin` 目录加入 PATH。此项目使用 Flutter 3.41.7、Dart 3.11，由 [Windows 构建脚本](../windows/player_runtime.cmake) 在首次编译时下载并核验固定版本的播放库。已校验的归档可从 `build/windows/x64` 重用。

Use Windows x64, Flutter 3.41.7 with Dart 3.11, Visual Studio's Desktop development with C++ workload and a Windows SDK. Add Flutter to PATH. The [Windows build](../windows/player_runtime.cmake) downloads pinned native SDKs at configure time, verifies SHA-256 and reuses valid archives from `build/windows/x64`.

```powershell
flutter doctor -v
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build windows --release
```

## 可选检查 / Optional checks

| 命令 / Command | 范围 / Scope |
| --- | --- |
| `flutter test tool/benchmark_test.dart -r expanded` | 300 条历史记录首屏、保存耗时和一万频道导入与筛选 / History and channel benchmarks |
| `flutter test tool/metadata_test.dart -r expanded` | 联网抽查示例订阅 / Live requests to the sample services |
| `.\tool\check-player.ps1` | 需 FFmpeg，使用本机生成的静音 MP4、HLS 测试首帧、续播、切集和直播切线 / Native playback with silent local fixtures, requires FFmpeg |
| `dart run tool/check_runtime.dart` | 构建 Release 后离线检查 DLL、接口版本与许可目录 / Verify local DLLs, API version and license files offline |
| `.\tool\check-portable.ps1 -Zip <zip>` | 运行可信的便携包，验证缺件、实际加载路径、首次启动、重启和升级，会访问示例站点 / Launch a trusted ZIP with its checksum and test startup, missing files and upgrades. Contacts sample sites. |
| `dart tool/bridge/check.dart` | 离线验证三种扩展示例、变更确认和超时，需要 Node.js 18+、Python 3.9+ 和 JDK 17+ / Offline companion checks |
| `flutter test test/examples_test.dart` | 用应用解析器核对配置文档示例 / Parse the documented examples |
| `flutter test tool/brand_test.dart` | 重建 PNG 图标和 Windows ICO / Regenerate the logo and Windows icon |

## 打包 / Packaging

```powershell
.\tool\package.ps1
```

脚本会构建 Release，在项目根目录输出 `ReelTide-Windows-x64.zip` 和 `.sha256` 校验文件。便携包包含应用、Flutter 运行时、插件、许可证、离线指南和可选的独立配套工具。[原生播放组件](third-party.md)已内置，首次启动无需另行下载。开发构建的 `data/tvbox.json` 可能含有私人信息，请在运行 `flutter clean` 前自行备份。

The script builds the app and writes `ReelTide-Windows-x64.zip` and its `.sha256` file to the project root. The archive includes the application, Flutter runtime, plugins, license notices, offline guides and the optional companion. [Playback libraries](third-party.md) ship inside the ZIP. Back up any local `data/tvbox.json` before running `flutter clean`. Never upload your build directory.

```powershell
.\tool\package.ps1 -SkipBuild -OutputDirectory build\distribution -VerifyCompanion
```

使用刚生成的 Release 构建，单独输出到 `build\distribution`。`-VerifyCompanion` 需要 Node.js，在解压后的目录中运行自带示例，验证播放库加载、完整许可目录、一次性配对、查找播放地址、撤销及退出。常规播放不依赖这些运行环境。执行原生播放检查后可运行 `flutter build windows --debug --target lib/main.dart` 恢复调试入口。

Use this command after building Release. It writes to a separate folder. With Node.js installed, `-VerifyCompanion` checks the extracted runtime and license files, then tests pairing, media resolution, revocation and exit. Normal playback does not require the companion runtimes. After native playback checks, rebuild the debug target with `flutter build windows --debug --target lib/main.dart`.
