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

  test('相对模板保留参数，同源台标回看与节目单使用列表请求头', () {
    final dir = readPlaylist(
      r'''#EXTM3U x-tvg-url="./guide/{date}?name={name}&id={id}"
#EXTINF:-1 tvg-id="n/2" tvg-logo="icon.png" tvg-name="海岸 & 2" catchup-source="../replay?t=${utc}&e={utcend}&Y={Y}{m}{d}{H}{M}{S}",海岸
live.m3u8
#EXTINF:-1 tvg-id="9" tvg-logo="https://other.test/b.png" catchup="append" catchup-source="?begin=$start&seconds={duration}",远方
https://other.test/v?id=1|X-Route=station''',
      base: 'https://source.test/a/list',
      defaults: {
        'cookie': 'private',
        'User-Agent': 'Agent',
        'x-token': 'value',
      },
    );
    final a = dir.stations.values.first, b = dir.stations.values.last;
    final time = DateTime(2026, 8, 2, 13, 20, 30);
    final show = Programme('演示', time, time.add(const Duration(minutes: 30)));
    final replay = replayUrl(
      a.replay,
      show,
      time: time.add(const Duration(hours: 1)),
    )!;
    expect(
      replay,
      'https://source.test/replay?t=${time.millisecondsSinceEpoch ~/ 1000}&e=${show.end.millisecondsSinceEpoch ~/ 1000}&Y=20260802132030',
    );
    expect(a.headersFor(replay)['cookie'], 'private');
    expect(a.headersFor(a.logo)['x-token'], 'value');
    expect(a.listings.single.feed.headers['cookie'], 'private');
    final url = Uri.parse(a.listings.single.url(time));
    expect(url.path, '/a/guide/2026-08-02');
    expect(url.queryParameters, {'name': '海岸 & 2', 'id': 'n/2'});
    final remote = replayUrl(
      b.replay,
      show,
      time: time.add(const Duration(hours: 1)),
    )!;
    expect(remote, startsWith('https://other.test/v?id=1&begin='));
    expect(remote, endsWith('seconds=1800'));
    expect(b.headersFor(remote), {'x-route': 'station', 'User-Agent': 'Agent'});
    expect(b.headersFor(b.logo), isNot(contains('cookie')));
    expect(b.listings.single.feed.headers['cookie'], 'private');
    expect(b.headers[b.urls.first], isNot(contains('x-token')));
    expect(
      replayUrl(
        'https://test.invalid/{utc}/{unknown}',
        show,
        time: time.add(const Duration(hours: 1)),
      ),
      isNull,
    );
  });

  test('跨列表隔离节目与检索词，同名合并时仍使用各自原始频道编号', () {
    LiveDirectory source(String host, String id, String label) => readPlaylist(
      '#EXTM3U url-tvg="https://$host.test/data?c={id}"\n#EXTINF:-1 tvg-id="$id",$label\nhttps://$host.test/media',
      base: 'https://$host.test/list',
      defaults: {'cookie': host},
    );
    final dir = LiveDirectory()
      ..merge(source('a', '1', '沿岸'))
      ..merge(source('b', '1', '绿洲'))
      ..merge(source('c', '22', '沿岸'));
    expect(dir.feeds, hasLength(3));
    final a = dir.stations.values.first, b = dir.stations.values.last;
    expect(a.listings.map((l) => l.url()), [
      'https://a.test/data?c=1',
      'https://c.test/data?c=22',
    ]);
    expect(b.listings.single.url(), 'https://b.test/data?c=1');
    expect(b.listings.single.feed.headers['cookie'], 'b');
    for (final f in dir.feeds) {
      final site = Uri.parse(f.address).host[0];
      final start = site == 'c' ? 1782873000 : 1782871200;
      f.guide.merge(
        parseGuide(
          '[{"start":$start,"end":${start + 1800},"title":"$site"}]',
          fallbackChannel: site == 'c' ? '22' : '1',
        ),
      );
    }
    expect(a.programmes.map((p) => p.title), ['a', 'c']);
    expect(b.programmes.single.title, 'b');
    expect(
      a
          .upcoming(DateTime.fromMillisecondsSinceEpoch(1782871300000))
          .next
          ?.title,
      'c',
    );
  });

  test('大列表异步解析和取消，不依赖主线程的网络对象', () async {
    final raw = List.generate(
      5000,
      (i) => '频道 $i,https://test.invalid/$i',
    ).join('\n');
    final box = Box(), scope = RequestScope();
    final dir = await box.broadcast(
      {'text': raw},
      userFile: true,
      scope: scope,
    );
    expect(dir.stations, hasLength(5000));
    expect(dir.stations.values.last.urls.single, 'https://test.invalid/4999');
    final pending = box.broadcast({'text': raw}, userFile: true, scope: scope);
    scope.cancel();
    await expectLater(pending, throwsA(isA<RequestCancelled>()));
  });
}
