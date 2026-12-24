import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('直播保留台标、节目单 ID、请求头、回看和备用链接', () {
    final result = readPlaylist(
      r'''#EXTM3U x-tvg-url="/week.xml"
#EXTINF:-1 group-title="测试" tvg-id="ch1" tvg-logo="/1.png" catchup-source="https://example.test/old?start={utc}&length={duration}",频道 A
#EXTVLCOPT:http-user-agent=Player
#EXTVLCOPT:http-referrer=https://example.test/home
stream.m3u8
测试,#genre#
频道 A,https://example.test/2|Referer=https%3A%2F%2Fexample.test%2Fx#https://example.test/3''',
      base: 'https://example.test/v/list',
    );
    expect(result.schedules, contains('https://example.test/week.xml'));
    final first = result.stations.values.single;
    expect(first.urls, hasLength(3));
    expect(first.id, 'ch1');
    expect(first.logo, 'https://example.test/1.png');
    expect(first.headers[first.urls.first]?['User-Agent'], 'Player');
    expect(
      first.headers[first.urls.first]?['Referer'],
      'https://example.test/home',
    );
    expect(first.headers[first.urls[1]]?['Referer'], 'https://example.test/x');
    expect(first.headers[first.urls.last], isEmpty);
    expect(first.preferred({first.urls[1]: 30, first.urls.first: 150}, {}), 1);
    expect(
      first.preferred(
        {first.urls[1]: 30, first.urls.first: 150},
        {first.urls[1]: false},
      ),
      0,
    );
    expect(
      requestHeaders({
        'Cookie': 'a=b',
        'Host': 'evil',
        'Some': '\\n\\n'.replaceAll(r'\n', '\n'),
      }),
      {'cookie': 'a=b'},
    );
  });
  test('远程订阅不能读取本机文件，用户明确选文件后才可读取', () async {
    final temp = Directory.systemTemp.createTempSync('reeltide-live');
    addTearDown(() => temp.deleteSync(recursive: true));
    final file = File('${temp.path}/list.txt')
      ..writeAsStringSync('分组,#genre#\n我的频道,https://example.test/a');
    final box = Box();
    await expectLater(
      box.broadcast({'file': file.path}),
      throwsFormatException,
    );
    final result = await box.broadcast({'file': file.path}, userFile: true);
    expect(result.stations.values.single.name, '我的频道');
    expect(
      (await box.broadcast({
        'text': '测试,https://example.test/a',
      }, userFile: true)).stations.values.single.name,
      '测试',
    );
  });
  test('XMLTV 按时区、频道 ID 和别名查找当前与下一节目', () {
    final guide = parseGuide(
      '''<tv><channel id="c1"><display-name>Studio 1</display-name></channel>
      <programme start="20260701103000 +0800" stop="20260701110000 +0800" channel="c1"><title>第二节</title></programme>
      <programme start="20260701100000 +0800" stop="20260701103000 +0800" channel="c1"><title>第一节</title></programme></tv>''',
    );
    final p = guide.upcoming('Studio-1', time: DateTime.utc(2026, 7, 1, 2, 5));
    expect(p.now?.title, '第一节');
    expect(p.next?.title, '第二节');
    expect(
      guide
          .upcoming('其他', id: 'c1', time: DateTime.utc(2026, 7, 1, 2, 30))
          .now
          ?.title,
      '第二节',
    );
    expect(guide.upcoming('不存在').now, isNull);
    expect(
      replayUrl(
        'https://example.test/a?start={utc}&duration={duration}',
        p.now!,
        time: DateTime.utc(2026, 7, 1, 4),
      ),
      endsWith('&duration=1800'),
    );
    expect(
      replayUrl(
        'https://example.test/a?start={utc}',
        p.now!,
        time: DateTime.utc(2026, 7, 1, 2, 2),
      ),
      isNull,
    );
    expect(replayUrl('', p.now!), isNull);
  });
  test('JSON 兼容跨午夜、嵌套和时间戳，忽略不完整节目', () {
    final data = parseGuide(
      '{"channel_name":"测试","date":"2026-12-01","epg_data":[{"start":"23:40","end":"00:10","title":"夜航"},{"title":"无效"}]}',
    );
    expect(
      data.upcoming('测试', time: DateTime(2026, 12, 2, 0, 1)).now?.title,
      '夜航',
    );
    final t = parseGuide(
      '{"channels":[{"id":"s","programmes":[{"title":"A","start":1782871200,"end":1782873000}]}]}',
    );
    expect(t.forStation('s').first.title, 'A');
    expect(() => parseGuide('{"data":[]}'), throwsFormatException);
  });
}
