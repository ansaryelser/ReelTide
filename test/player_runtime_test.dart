import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/main.dart';
import 'package:reeltide/player_runtime.dart';

class _FakeRuntime extends PlayerRuntime {
  _FakeRuntime() : super(Directory.systemTemp);
  int attempts = 0;

  @override
  Future<void> install(SetupProgress update) async {
    attempts++;
    update('下载 libmpv', .5);
    if (attempts == 1) {
      throw const FormatException('Invalid checksum');
    }
  }
}

void main() {
  testWidgets('首次启动需要确认，校验失败时可重试', (tester) async {
    final runtime = _FakeRuntime();
    var launches = 0;
    await tester.pumpWidget(
      PlayerSetup(runtime, () async {
        launches++;
      }),
    );
    expect(runtime.attempts, 0);
    expect(find.text('下载并继续'), findsOneWidget);
    await tester.tap(find.text('下载并继续'));
    await tester.pumpAndSettle();
    expect(launches, 0);
    expect(find.textContaining('校验失败'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(runtime.attempts, 2);
    expect(launches, 1);
  });

  test('完整目录不联网，不改写用户配置', () async {
    final folder = await Directory.systemTemp.createTemp('ReelTide-local-');
    addTearDown(() => folder.delete(recursive: true));
    final runtime = PlayerRuntime(folder);
    expect(runtime.ready, isFalse);
    final profile = File('${folder.path}/tvbox.json')..writeAsStringSync('{}');
    for (final item in playerBundles.expand((b) => b.files)) {
      File('${folder.path}/$item').writeAsStringSync('fixture');
    }
    expect(runtime.ready, isTrue);
    await runtime.install((_, _) => fail('Should not download existing files'));
    expect(profile.readAsStringSync(), '{}');
  });

  test('同长度错误内容在解压前被拦截', () async {
    final folder = await Directory.systemTemp.createTemp('ReelTide-hash-');
    addTearDown(() => folder.delete(recursive: true));
    final archive = File('${folder.path}/fixture.7z')
      ..writeAsBytesSync([1, 2, 3]);
    final bundle = (
      name: 'fixture',
      url: 'https://example.invalid/file.7z',
      bytes: 3,
      digest: '0' * 64,
      files: ['example.dll'],
    );
    await expectLater(
      PlayerRuntime.extractVerified(bundle, archive, folder),
      throwsA(isA<FormatException>()),
    );
    expect(folder.listSync(), hasLength(1));
  });
}
