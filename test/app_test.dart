import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';
import 'package:reeltide/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('CMS 查询参数保留与详情模板补全', () {
    expect(
      Uri.parse(
        cmsUrl('https://a/vod?key=abc', {'wd': '猫 & 狗'}),
      ).queryParameters,
      {'key': 'abc', 'wd': '猫 & 狗'},
    );
    expect(
      cmsUrl('https://a/{ac}?pg={page}', {
        'ac': 'detail',
        'pg': '2',
        'ids': '9',
      }),
      'https://a/detail?pg=2&ids=9',
    );
  });
  test('XML 与多线路选集', () {
    final data = parseCms(
      r'<rss><list><video><id>1</id><name>ABC</name><dl><dd flag="a">上$https://a/1#下$https://a/2</dd><dd flag="b">https://b/1</dd></dl></video></list></rss>',
    );
    final result = lines(data['list'][0]);
    expect(result.first.episodes.last.name, '下');
    expect(result.last.name, 'b');
    expect(result.last.episodes.single.url, 'https://b/1');
  });
  test('网页规则相对路径', () {
    final v = parseHtml(
      '<li><a href="/p">电影</a></li>',
      'https://a/search',
      {},
      false,
    );
    expect(v['list'][0]['vod_id'], 'https://a/p');
    final d = parseHtml(
      '<h1>电影</h1><div class="playlist"><a href="/a.mp4">全片</a></div>',
      'https://a/p',
      {},
      true,
    );
    expect(lines(d['list'][0]).single.episodes.single.url, 'https://a/a.mp4');
  });
  test('M3U 和 TXT 按组去重', () {
    final Channels c = {};
    parseLive('#EXTM3U\n#EXTINF:-1 group-title="新闻",频道\nhttps://a/1', c);
    parseLive('新闻,#genre#\n频道,https://a/1#https://a/2', c);
    expect(c['新闻']!['频道'], ['https://a/1', 'https://a/2']);
  });
  test('内置配置、同步失败保留原数据与历史去重', () async {
    final d = Directory.systemTemp.createTempSync();
    addTearDown(() => d.deleteSync(recursive: true));
    final b = Box()..file = File('${d.path}/data.json');
    await b.sync(bundled);
    expect(b.enabled.length, 5);
    expect(b.sections.length, 5);
    final bad = File('${d.path}/bad.json')..writeAsStringSync('{}');
    await expectLater(b.sync(bad.path, old: bundled), throwsFormatException);
    expect(b.enabled.length, 5);
    final v = {'vod_id': 1, 'site': b.enabled.first};
    b.record('history', v);
    b.record('history', {...v, 'position': 3});
    expect(
      jsonDecode(b.file.readAsStringSync())['history'].single['position'],
      3,
    );
  });
  test('分类映射保留每站叶子编号', () {
    final tree = categoryTree([
      {'type_id': 1, 'type_name': '电影片', 'type_pid': 0},
      {'type_id': 7, 'type_pid': 1, 'type_name': '动作片'},
    ]);
    expect(tree, {
      '电影': {'动作片': '7'},
    });
  });
  testWidgets('折叠导航与有记录的首页', (tester) async {
    tester.view.physicalSize = const Size(760, 520);
    tester.view.devicePixelRatio = 1;
    box.data = {
      'history': [
        {
          'vod_id': 1,
          'vod_name': '本地测试',
          'site': {'uid': 'demo', 'name': '演示'},
          'episode': '第 1 集',
          'ratio': 0.5,
        },
      ],
    };
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('继续观看'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.star_border_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('观看历史'));
    await tester.pumpAndSettle();
    expect(find.text('本地测试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Windows 主导航与设置页面', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    box.file = File('test.json');
    box.data = {};
    await tester.pumpWidget(const App(version: '1.2.3'));
    await tester.pumpAndSettle();
    expect(find.text('v1.2.3'), findsOneWidget);
    for (final n in ['分类浏览', '聚合搜索', '电视直播', '收藏与历史', '影视源', '设置', '首页']) {
      await tester.tap(find.text(n).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
