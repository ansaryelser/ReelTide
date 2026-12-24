// Run through tool/package.ps1 -VerifyCompanion on the just-built ZIP.
// The executable and the sample come from the same local build.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

import 'check_runtime.dart' show verifyPlayerBundle;

void main() {
  const root = String.fromEnvironment('PORTABLE_CHECK');
  test('压缩包保留依赖许可并且没有个人数据', () async {
    expect(root.isNotEmpty, isTrue, reason: 'Use package.ps1 -VerifyCompanion');
    final notice = File('$root/data/flutter_assets/NOTICES.Z');
    final entries = utf8.decode(gzip.decode(await notice.readAsBytes()));
    for (final package in ['lpinyin', 'crypto', 'media_kit']) {
      expect(
        entries.contains(package),
        isTrue,
        reason: 'Missing notice for $package',
      );
    }
    expect(File('$root/data/tvbox.json').existsSync(), isFalse);
    expect(
      File('$root/media_kit_libs_windows_video_plugin.dll').existsSync(),
      isFalse,
    );
  });

  test('解压后可离线验证并加载包内播放库', () async {
    if (root.isEmpty) throw StateError('Use package.ps1 -VerifyCompanion');
    await verifyPlayerBundle(Directory(root));
    final doc = await File('$root/third-party.md').readAsString();
    expect(doc, contains('LGPL-3.0-or-later'));
    expect(doc, contains('sources.tar.xz'));
    expect(File('$root/data/tvbox.json').existsSync(), isFalse);
  });
  test('从解压后的目录配对、检索、解析并撤销，配套工具能够正常退出', () async {
    if (root.isEmpty) throw StateError('Use package.ps1 -VerifyCompanion');
    final tools = Directory('$root/tools').absolute;
    final child = await Process.start('${tools.path}/ReelTide-Bridge.exe', [
      '--plugin',
      './samples/media.mjs',
      '--port',
      '0',
      '--trust-local-code',
    ], workingDirectory: tools.path);
    final ready = Completer<void>();
    String code = '', address = '';
    // Secrets are used in memory for the one-shot session, never logged.
    final events = child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (line.startsWith('Pair once within 5 minutes:') &&
                code.isEmpty) {
              code = line.split(' ').last;
            }
            if (line.startsWith('http://127.0.0.1:')) address = line;
            if (!ready.isCompleted && address.isNotEmpty && code.isNotEmpty) {
              ready.complete();
            }
          },
          onDone: () {
            if (!ready.isCompleted) {
              ready.completeError(StateError('Companion did not start'));
            }
          },
        );
    final errors = child.stderr.drain<void>();
    try {
      await ready.future.timeout(const Duration(seconds: 12));
      final box = Box();
      final grant = await box.pairDevice(address, code, searchable: true);
      await expectLater(
        box.pairDevice(address, code),
        throwsA(isA<HttpException>()),
      );
      final site = box.enabled.single;
      final item = maps((await box.fetch(site, wd: '示例'))['list']).single;
      expect(title(item), '配对示例');
      final detail = await box.details(item);
      final group = lines(detail).single;
      final media = await box.media(
        group.episodes.single,
        null,
        detail,
        group.name,
      );
      expect(media.url, 'https://example.invalid/sample.mp4');
      await box.unpairDevice(grant);
      expect(box.enabled, isEmpty);
      child.stdin.writeln('q');
      await child.stdin.flush();
      expect(await child.exitCode.timeout(const Duration(seconds: 10)), 0);
    } finally {
      child.kill();
      await events.cancel();
      await errors;
    }
  }, timeout: const Timeout(Duration(seconds: 65)));
}
