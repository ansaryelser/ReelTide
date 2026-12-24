import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/main.dart';
import 'package:reeltide/player_runtime.dart';

void main() {
  testWidgets('仅在组件异常时提示完整解压，重试不会重复启动', (tester) async {
    final pending = Completer<void>();
    var attempts = 0;
    await tester.pumpWidget(
      PlayerRepair('缺少或无法读取 libmpv-2.dll', () async {
        attempts++;
        await pending.future;
      }),
    );
    expect(find.textContaining('libmpv-2.dll'), findsOneWidget);
    expect(find.textContaining('整个 ZIP'), findsOneWidget);
    expect(find.textContaining('下载'), findsNothing);
    expect(attempts, 0);
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(attempts, 1);
    await tester.tap(find.text('正在检查'));
    expect(attempts, 1);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
  });

  late Directory folder;
  File library(String name) => File('${folder.path}/$name');

  setUp(() {
    folder = Directory.systemTemp.createTempSync('ReelTide 播放组件 ');
    addTearDown(() => folder.deleteSync(recursive: true));
  });

  test('完整目录可直接启动，允许替换动态库，也不会更改配置', () {
    final profile = library('tvbox.json')..writeAsStringSync('{}');
    for (final name in [...playerLibraries, 'media_kit_video_plugin.dll']) {
      library(name).writeAsStringSync('fixture');
    }
    final dll = File(playerLibraryPath(folder));
    expect(
      FileSystemEntity.identicalSync(dll.path, library(mpvLibrary).path),
      isTrue,
    );
    dll.writeAsStringSync('compatible alternative');
    expect(playerLibraryPath(folder), dll.path);
    expect(profile.readAsStringSync(), '{}');
    expect(folder.listSync(), hasLength(playerLibraries.length + 2));
  });

  test('缺少、空白和同名目录均可识别，补齐后原地重试', () {
    for (final name in [...playerLibraries, 'media_kit_video_plugin.dll']) {
      library(name).writeAsStringSync('fixture');
    }
    library('libEGL.dll').deleteSync();
    library('libGLESv2.dll').writeAsStringSync('');
    final invalid = library('zlib.dll')..deleteSync();
    Directory(invalid.path).createSync();
    expect(
      () => playerLibraryPath(folder),
      throwsA(
        isA<FileSystemException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('libEGL.dll'),
            contains('libGLESv2.dll'),
            contains('zlib.dll'),
            isNot(contains(mpvLibrary)),
          ),
        ),
      ),
    );
    Directory(invalid.path).deleteSync();
    for (final name in playerLibraries) {
      library(name).writeAsStringSync('fixture');
    }
    expect(playerLibraryPath(folder), endsWith(mpvLibrary));
  });
}
