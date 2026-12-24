import 'dart:io';

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('内置直播列表分组', () async {
    final src = jsonDecode(
      File('assets/public-sources.json').readAsStringSync(),
    );
    final Channels groups = {};
    parseLive(await Box().get(src['lives'][0]['url']), groups);
    stdout.writeln([
      groups.length,
      groups.values.fold<int>(0, (a, g) => a + g.length),
    ]);
    expect(groups, isNotEmpty);
  });
  test('内置站点元数据检查', () async {
    final b = Box()
      ..data = {
        'timeout': 30,
        'sources': [
          jsonDecode(File('assets/public-sources.json').readAsStringSync()),
        ],
      };
    await Future.wait(
      b.sections.map((r) async {
        final s = r['site'];
        stdout.writeln(s['name']);
        final rows = maps((await b.fetch(s, t: str(r['typeId'])))['list']);
        stdout.writeln([s['name'], 'home', rows.length]);
        final cats = categoryTree(
          maps((await b.fetch(s, categories: true))['class']),
        );
        final hits = maps((await b.fetch(s, wd: '庆余年'))['list']);
        stdout.writeln([s['name'], 'search', hits.length]);
        final full = maps(
          (await b.fetch(
            s,
            ids: str((hits.firstOrNull ?? rows.first)['vod_id']),
          ))['list'],
        );
        final n = lines(full.first).length;
        stdout.writeln(
          '${s["name"]} 首页 ${rows.length}, 大类 ${cats.length}, 搜索 ${hits.length}, 线路 $n',
        );
        expect(rows, isNotEmpty);
        expect(cats, isNotEmpty);
        expect(n, greaterThan(0));
      }),
    );
  }, timeout: const Timeout(Duration(seconds: 75)));
}
