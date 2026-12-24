import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

/// The same upstream archives used by media_kit_libs_windows_video 1.0.11.
/// The public ZIP contains neither of these archives nor their extracted DLLs.
typedef PlayerBundle = ({
  String name,
  String url,
  int bytes,
  String digest,
  List<String> files,
});

const playerBundles = <PlayerBundle>[
  (
    name: 'libmpv',
    url:
        'https://github.com/media-kit/libmpv-win32-video-build/releases/'
        'download/2023-09-24/mpv-dev-x86_64-20230924-git-652a1dd.7z',
    bytes: 8785710,
    digest: 'dce982222d7a23e4a1c6f0fb6cc39f6e899a6714624b95ea49cff6558ee97572',
    files: ['libmpv-2.dll'],
  ),
  (
    name: 'ANGLE',
    url:
        'https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/'
        'releases/download/v1.0.1/ANGLE.7z',
    bytes: 5035414,
    digest: 'cc5911bb15d596fd5a2b362613ad35b7093b427117269a7359054a65746a5f9a',
    files: [
      'd3dcompiler_47.dll',
      'libEGL.dll',
      'libGLESv2.dll',
      'vk_swiftshader.dll',
      'vulkan-1.dll',
      'zlib.dll',
    ],
  ),
];

typedef SetupProgress = void Function(String stage, double fraction);

class PlayerRuntime {
  PlayerRuntime(this.directory);
  final Directory directory;

  File _target(String name) => File('${directory.path}/$name');

  bool _missing(String name) => !_target(name).existsSync();

  bool get ready => playerBundles.every((b) => !b.files.any(_missing));

  Future<void> install(SetupProgress update) async {
    final pending = playerBundles.where((b) => b.files.any(_missing)).toList();
    if (pending.isEmpty) return;
    final total = pending.fold<int>(0, (n, b) => n + b.bytes);
    final temp = await directory.createTemp('.reeltide-');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      var prior = 0;
      for (final bundle in pending) {
        final archive = File('${temp.path}/${bundle.name}.7z');
        update('连接 GitHub · ${bundle.name}', prior / total);
        final request = await client.getUrl(Uri.parse(bundle.url));
        final response = await request.close().timeout(
          const Duration(seconds: 35),
        );
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        final output = archive.openWrite();
        var bytes = 0;
        try {
          await for (final block in response.timeout(
            const Duration(seconds: 25),
          )) {
            bytes += block.length;
            if (bytes > bundle.bytes) throw const FormatException('文件过大');
            output.add(block);
            update('下载 ${bundle.name}', (prior + bytes) / total);
          }
          await output.flush();
        } finally {
          await output.close();
        }
        prior += bytes;
        update('校验并解压 ${bundle.name}', prior / total);
        await extractVerified(bundle, archive, temp);
      }
      // Stage all downloads before publishing anything. A retry after an
      // interruption preserves existing files and only fills missing ones.
      for (final bundle in pending) {
        for (final name in bundle.files.where(_missing)) {
          await File('${temp.path}/$name').rename(_target(name).path);
        }
      }
    } finally {
      client.close(force: true);
      try {
        await temp.delete(recursive: true);
      } on FileSystemException {
        // The OS may temporarily hold the archive while scanning new files.
      }
    }
  }

  static Future<void> extractVerified(
    PlayerBundle bundle,
    File archive,
    Directory stage,
  ) async {
    final path = archive.path;
    if (await archive.length() != bundle.bytes ||
        await Isolate.run(
              () async =>
                  (await sha256.bind(File(path).openRead()).first).toString(),
            ) !=
            bundle.digest) {
      throw const FormatException('SHA-256 校验失败，已停止安装');
    }
    final tar = '${Platform.environment['SystemRoot']}/System32/tar.exe';
    if (!await File(tar).exists()) {
      throw const ProcessException('tar.exe', [], '找不到 Windows tar.exe');
    }
    final result = await Process.run(tar, [
      '-xf',
      path,
      '-C',
      stage.path,
      ...bundle.files,
    ]);
    for (final name in bundle.files) {
      final dll = File('${stage.path}/$name');
      if (result.exitCode != 0 ||
          !await dll.exists() ||
          await dll.length() == 0) {
        throw const ProcessException('tar.exe', [], '解压播放组件失败');
      }
    }
  }
}
