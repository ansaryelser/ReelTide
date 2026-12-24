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
  PlayerRuntime(this.directory, {this.onDiagnostic});
  final Directory directory;
  final void Function(String)? onDiagnostic;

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
        await extractVerified(
          bundle,
          archive,
          temp,
          onDiagnostic: onDiagnostic,
        );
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
    Directory stage, {
    void Function(String)? onDiagnostic,
  }) async {
    final path = archive.path;
    if (await archive.length() != bundle.bytes ||
        await Isolate.run(
              () async =>
                  (await sha256.bind(File(path).openRead()).first).toString(),
            ) !=
            bundle.digest) {
      throw const FormatException('SHA-256 校验失败，已停止安装');
    }
    // Some Windows tar builds cannot read 7z archives or non-ASCII paths.
    // Set the working directory via the native process API, keeping the tool's
    // arguments ASCII. Only invoke absolute paths to known local extractors.
    final input = archive.parent.absolute.path == stage.absolute.path
        ? archive.uri.pathSegments.last
        : archive.absolute.path;
    final tools = <String, List<String>>{
      if (Platform.environment['SystemRoot'] case final String root)
        '$root/System32/tar.exe': ['-xf', input, ...bundle.files],
      for (final dir in {
        Platform.environment['ProgramFiles'],
        Platform.environment['ProgramFiles(x86)'],
      }.whereType<String>())
        '$dir/7-Zip/7z.exe': ['e', '-y', '-aoa', input, ...bundle.files],
    };
    final errors = <String>[];
    for (final tool in tools.entries) {
      if (!await File(tool.key).exists()) continue;
      final name = tool.key.split('/').last;
      try {
        final result = await Process.run(
          tool.key,
          tool.value,
          workingDirectory: stage.absolute.path,
        );
        final complete = bundle.files.every((dll) {
          final file = File('${stage.path}/$dll');
          return file.existsSync() && file.lengthSync() > 0;
        });
        if (result.exitCode == 0 && complete) {
          onDiagnostic?.call('${bundle.name} extracted with $name');
          return;
        }
        errors.add(
          '$name exit ${result.exitCode}: ${result.stderr.toString().trim()}',
        );
      } on ProcessException catch (error) {
        errors.add('$name: ${error.message}');
      }
      onDiagnostic?.call(errors.last);
    }
    throw ProcessException(
      'tar.exe / 7z.exe',
      const [],
      errors.isEmpty ? '未找到解压工具' : errors.join('\n'),
    );
  }
}
