# 第三方组件 / Third-party components

映潮源码使用 MIT 许可证。下列组件保留各自的版权和许可条款。

The MIT license covers ReelTide's source. Third-party components retain their own licenses and copyright notices.

- [TVBox Desktop](https://github.com/hgtuj5688/tvbox-desktop/tree/53666f93c882606cec48f8e1299d879c05957ddc) · MIT · Copyright (c) 2026 hgtuj5688. The bundled JSON sample comes from [public-sources.json](https://github.com/hgtuj5688/tvbox-desktop/blob/53666f93c882606cec48f8e1299d879c05957ddc/samples/public-sources.json).
- [Flutter](https://github.com/flutter/flutter) · BSD-3-Clause. The packaged engine, Dart packages and fonts include notices in `data/flutter_assets/NOTICES.Z` (gzip).
- [media_kit](https://github.com/media-kit/media-kit) and its Flutter plugins · MIT · Copyright (c) 2021 & onwards Hitesh Kumar Saini.
- [volume_controller](https://pub.dev/packages/volume_controller) · MIT · Copyright (c) 2021 kurenai7968.

## 播放组件 / Playback runtime

应用优先使用 Windows 自带的 `tar.exe`，失败时会尝试默认安装目录中的 [7-Zip](https://www.7-zip.org/)。应用不会自行安装解压工具。

The app uses Windows `tar.exe` first, then tries [7-Zip](https://www.7-zip.org/) if already installed in its default directory. It does not install extraction tools.

Windows 发布包不含以下两个压缩包及其 DLL。首次启动经确认后，应用从原发布地址下载并校验文件。离线安装时，请用 `Get-FileHash -Algorithm SHA256` 核对压缩包，再将下列 DLL 解压到 `ReelTide.exe` 同级。

The public ZIP omits the following native libraries. With your approval, the first-run screen downloads the exact archives selected by `media_kit_libs_windows_video` and verifies them before extraction. For offline installation, check each archive with `Get-FileHash -Algorithm SHA256` and extract the listed DLLs next to `ReelTide.exe`.

| 组件 / Component | SHA-256 |
| --- | --- |
| [libmpv 2023-09-24](https://github.com/media-kit/libmpv-win32-video-build/releases/download/2023-09-24/mpv-dev-x86_64-20230924-git-652a1dd.7z) | `dce982222d7a23e4a1c6f0fb6cc39f6e899a6714624b95ea49cff6558ee97572` |
| [ANGLE v1.0.1](https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z) | `cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a` |

- libmpv — `libmpv-2.dll`
- ANGLE — `d3dcompiler_47.dll`, `libEGL.dll`, `libGLESv2.dll`, `vk_swiftshader.dll`, `vulkan-1.dll`, `zlib.dll`

[mpv license](https://github.com/mpv-player/mpv/blob/652a1dd90711839acdccc08004056d25514ef2d8/Copyright) · [FFmpeg build configuration](https://github.com/media-kit/libmpv-win32-video-cmake/blob/f5a6f879c9b8bef6a73e52c8c0f35e51636c96e5/packages/ffmpeg.cmake) · [ANGLE](https://github.com/google/angle) · [FFmpeg licensing](https://ffmpeg.org/legal.html)

重新分发前请另行核对原生依赖许可。请勿将已安装的应用目录作为发布包上传。

Review the native dependencies’ terms before redistributing them. Do not upload an installed application directory as a public release.
