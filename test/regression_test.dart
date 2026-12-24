import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('带注释、尾逗号、URL 和 HTML 别名的订阅', () {
    final s = parseConfig(r'''{
 // 测试
 "sites":[{"url":"/find?key={wd}","rule":{"vodList":"li","image":"img"},"name":"a,}","key":"a"}, /*重复*/{"api":"http://wrong","key":"a"},],
 "lives":["//a.example/stream"],}''', 'https://demo.test/path');
    expect(s['sites'].length, 1);
    expect(s['sites'][0]['api'], 'https://demo.test/find?key={wd}');
    expect(s['sites'][0]['name'], 'a,}');
    expect(s['sites'][0]['rules']['pic'], 'img');
    expect(s['lives'][0]['url'], 'https://a.example/stream');
  });
  test('拒绝以空清单覆盖已有配置', () {
    for (final s in [
      '[]',
      '{}',
      '{"sites":[]}',
      '{"sites":[{}]}',
      '{"lives":[5]}',
    ]) {
      expect(() => parseConfig(s, bundled), throwsFormatException);
    }
  });
  test('频道名含逗号、EXTGRP、tvg-name 与重复线路', () {
    final Channels groups = {};
    parseLive('''#EXTM3U
#EXTINF:-1 tvg-name="One, Two" group-title='Channel',News, East
https://a/1
#EXTINF:-1 tvg-name="Sky",
#EXTGRP:World
http://b
World,#genre#
Sky,http://b#https://c''', groups);
    expect(groups['Channel']?['News, East'], ['https://a/1']);
    expect(groups['World']?['Sky'], ['http://b', 'https://c']);
  });
  test('异常数据备份与恢复', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final b = Box()..file = File('${dir.path}/store.json');
    b.file.writeAsStringSync('{');
    await b.readStore();
    expect(b.enabled.length, 5);
    expect(b.recoveryNotice, isNotNull);
    expect(dir.listSync().where((f) => f.path.contains('.damaged-')).length, 1);
    b.file.writeAsStringSync(
      jsonEncode({
        'sources': [],
        'parallel': 0,
        'history': [
          {
            'site': {'uid': 'test'},
            'vod_id': 'a',
            'ratio': 'invalid',
            'vod_play_url': 'secret',
          },
        ],
      }),
    );
    await b.readStore();
    expect(b.parallel, 6);
    expect(b.enabled, isEmpty);
    expect(b.data['history'].single['ratio'], 0);
    expect(b.data['history'].single.containsKey('vod_play_url'), isFalse);
  });
  test('网页懒加载与恶意或损坏的图片地址', () {
    final res = parseHtml(
      '<li><a href="/vod">Name</a><img data-original="/real.jpg" src="about:blank"/></li>',
      'https://test/1',
      {},
      false,
    );
    expect(res['list'].first['vod_pic'], 'https://test/real.jpg');
    expect(absolute('https://a', 'file:///my.exe'), '');
    expect(absolute('https://a', 'http://[bad'), '');
    expect(web('https:///'), isFalse);
  });
  test('CMS 嵌套响应和失败代码', () {
    expect(parseCms('{"data":{"list":[]}}')['list'], isEmpty);
    expect(
      () => parseCms('{"code":0,"msg":"bad","list":[]}'),
      throwsFormatException,
    );
  });

  test('同片跨站合并时区分年份、重复和不同版本', () {
    J v(String site, int id, int year) => {
      'site': {'uid': site},
      'vod_id': id,
      'vod_name': '示例',
      'vod_year': year,
    };
    final res = mergeVideos([
      v('a', 1, 2020),
      v('a', 1, 2020),
      v('b', 5, 2020),
      v('c', 2, 2015),
      v('b', 4, 2020),
    ]);
    expect(res.length, 3);
    expect(maps(res.first['alternates']), hasLength(2));
  });
  test('自动切线按集名匹配，片尾从头播放', () {
    const eps = [
      (name: 'EP2', url: 'http://a/1'),
      (name: 'EP01', url: 'http://a/2'),
    ];
    expect(matchEpisode(eps, '第01集'), 1);
    expect(
      resumeSeconds({'episode': '第1集', 'position': 39, 'ratio': 0.6}, eps[1]),
      39,
    );
    expect(
      resumeSeconds({'episode': '第1集', 'position': 39, 'ratio': 0.97}, eps[1]),
      0,
    );
    expect(
      resumeSeconds({'episode': '第3集', 'position': 39, 'ratio': 0.3}, eps[1]),
      0,
    );
  });
  test('多线路中忽略损坏条目、保留带美元符的查询参数', () {
    final ls = lines({
      'vod_play_from': r'a$$$b',
      'vod_play_url': r'无效$garbage$$$第1集$https://a/v?key=a$b',
    });
    expect(ls.single.name, 'b');
    expect(ls.single.episodes.single.url, r'https://a/v?key=a$b');
  });
  test('订阅中的内嵌频道兼容 url 和 urls', () async {
    final c = await Box().channels({
      'name': '本地',
      'channels': [
        {'name': 'A', 'url': 'http://example.test'},
        {
          'name': 'B',
          'urls': ['http://example.test/2', 'http://example.test/3'],
        },
      ],
    });
    expect(c['本地']!['A'], hasLength(1));
    expect(c['本地']!['B'], hasLength(2));
  });
}
