# 第三方组件 / Third-party components

映潮源码使用 MIT 许可证。下列组件保留各自的版权和许可条款。

The MIT license covers ReelTide's source. Third-party components retain their own licenses and copyright notices.

- [TVBox Desktop](https://github.com/hgtuj5688/tvbox-desktop/tree/53666f93c882606cec48f8e1299d879c05957ddc) · MIT · Copyright (c) 2026 hgtuj5688. The bundled JSON sample comes from [public-sources.json](https://github.com/hgtuj5688/tvbox-desktop/blob/53666f93c882606cec48f8e1299d879c05957ddc/samples/public-sources.json).
- [Flutter](https://github.com/flutter/flutter) · BSD-3-Clause. The packaged engine, Dart packages and fonts include notices in `data/flutter_assets/NOTICES.Z` (gzip).
- [media_kit](https://github.com/media-kit/media-kit) and its Flutter plugins · MIT · Copyright (c) 2021 & onwards Hitesh Kumar Saini.
- [volume_controller](https://pub.dev/packages/volume_controller) · MIT · Copyright (c) 2021 kurenai7968.

## 随包播放组件 / Bundled playback runtime

Windows x64 便携包已包含播放组件。应用启动时从 `ReelTide.exe` 同级目录加载 DLL，无需下载或安装 7-Zip。完整解压即可使用。公共示例订阅和在线媒体仍需要联网。

Extract the entire Windows x64 ZIP. The player loads the bundled DLLs next to `ReelTide.exe` without a first-run download or an external extractor. The sample subscription and online media require network access.

### libmpv

`libmpv-2.dll` 以动态库形式分发，适用 **GNU LGPL 第 3 版或更高版本**。它使用 mpv 的 LGPL 构建和 FFmpeg。关闭应用后，可以将该文件替换为自行修改、兼容 mpv 客户端 API 2 的 x64 构建。可为调试修改而进行逆向工程。许可全文、版权声明、依赖版本和构建信息保存在 ZIP 的 `licenses/libmpv/`。

The separate, unmodified `libmpv-2.dll` is distributed under **LGPL-3.0-or-later**. It includes mpv (`-Dgpl=false`) and FFmpeg (`--disable-gpl --disable-nonfree --enable-version3`). Each part retains its original license. You may modify the library and reverse engineer the application to debug those changes. Close the app and replace the DLL with a compatible x64 build of the mpv client API 2. See `licenses/libmpv/BUILDINFO.txt`, `mpv/Copyright`, `ffmpeg/COPYING.LGPLv3` and `ffmpeg/COPYING.GPLv3` under that directory.

对应源码和构建脚本随 [ReelTide 正式版](https://github.com/ansaryelser/ReelTide/releases) 单独发布，文件名为 `libmpv-windows-20261113-2-sources.tar.xz`。使用播放器无需下载源码。下表提供同一份上游源码和构建归档的固定地址。

The [ReelTide release](https://github.com/ansaryelser/ReelTide/releases) provides the corresponding source and build recipe as a separate `libmpv-windows-20261113-2-sources.tar.xz` asset. Playback does not require this file. The table links to the identical upstream source and SDK archives.

| 归档 / Archive | SHA-256 |
| --- | --- |
| [libmpv x64](https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261113-2/mpv-dev-x86_64-20261113-git-0b7ed67.7z) | `c774ffc6b8891e3891cfc62550c9553e402881311ee44751f06691e5b869aeaf` |
| [对应源码 / Corresponding source](https://github.com/immuch360/libmpv-builds/releases/download/libmpv-windows-20261113-2/libmpv-windows-20261113-2-sources.tar.xz) | `7183615e85410957e71a7c3927356019d329591121fdf24fb90f29b8cf4f9073` |
| [ANGLE v1.0.1](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z) | `cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a` |

[构建说明 / Build instructions](https://github.com/immuch360/libmpv-builds/tree/d395829394c546115c54996c84ac183f68fcdd77) · [许可清单 / License inventory](https://github.com/immuch360/libmpv-builds/blob/d395829394c546115c54996c84ac183f68fcdd77/NOTICES.md) · [FFmpeg](https://ffmpeg.org/legal.html)

Portions of this software are copyright © The FreeType Project (https://freetype.org). All rights reserved.

This software is based in part on the work of the Independent JPEG Group.

### ANGLE

`libEGL.dll` and `libGLESv2.dll` use the Direct3D backend of [ANGLE](https://github.com/google/angle/tree/2693b03eba82) (BSD-3-Clause). The bundle includes `zlib.dll`. See `licenses/ANGLE/LICENSE.txt` and `licenses/ANGLE/zlib-LICENSE.txt` for the notices. The Direct3D shader compiler comes from Windows.
