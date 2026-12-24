import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/main.dart';
import 'package:reeltide/core.dart';

List<J> fixture(int count) {
  final source = {
    'uid': 'a',
    'name': '长剧模拟站',
    'api': 'https://example.invalid/api',
  };
  final episodes = List.generate(
    100,
    (i) => '第$i集\$https://example.invalid/vod/$i/index.m3u8',
  ).join('#');
  return List.generate(
    count,
    (i) => <String, dynamic>{
      'vod_id': i,
      'vod_name': '模拟影片 $i',
      'vod_content': '内容' * 300,
      'site': source,
      'vod_play_url': episodes,
      'vod_play_from': '高清',
      'episode': '第 1 集',
      'ratio': 0.6,
      'position': 12,
    },
  );
}

void main() {
  test('300 条历史存盘开销', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final b = Box()..file = File('${dir.path}/data.json');
    final list = fixture(300);
    // Populate through the real record path, including any compaction on save.
    for (final item in list) {
      b.record('history', item);
    }
    final t = Stopwatch()..start();
    for (int k = 0; k < 10; k++) {
      b.record('history', {...list.last, 'position': k + 13});
    }
    stdout.writeln(
      'SIZE=${b.file.lengthSync()} bytes; WRITE10=${t.elapsedMilliseconds} ms',
    );
  }, timeout: const Timeout(Duration(seconds: 90)));
  testWidgets('长列表首屏实际构建数量', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    box.data = {'history': fixture(300)};
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Library(true))),
    );
    await tester.pumpAndSettle();
    final count = find
        .textContaining('模拟影片 ', skipOffstage: false)
        .evaluate()
        .length;
    stdout.writeln('BUILT=$count');
    expect(tester.takeException(), isNull);
  });

  test('一万频道导入与连续拼音筛选', () async {
    final input = List.generate(
      10000,
      (i) => '海岸频道 $i,https://media.invalid/stream/$i',
    ).join('\n');
    final clock = Stopwatch()..start();
    final dir = await Box().broadcast({'text': input}, userFile: true);
    final loaded = clock.elapsedMilliseconds;
    clock.reset();
    final results = <int>[];
    for (final term in ['ha', 'hapd', 'hapd9', 'hapd99', 'hapd9999']) {
      results.add(dir.search(term).length);
    }
    stdout.writeln(
      'CHANNELS=${dir.stations.length} LOAD=${loaded}ms FILTER5=${clock.elapsedMilliseconds}ms',
    );
    expect(results, [10000, 10000, 1111, 111, 1]);
  });
}
