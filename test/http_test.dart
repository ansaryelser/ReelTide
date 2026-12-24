import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('站点、规则、榜单与多画质输出以实际响应位置为准，保留不透明集号', () async {
    final h = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => h.close(force: true));
    final box = Box(), base = 'http://127.0.0.1:${h.port}';
    final ids = <String>[];
    h.listen((r) async {
      final path = r.uri.path, q = r.uri.queryParameters;
      if (!path.startsWith('/new/')) {
        if (q.containsKey('play')) ids.add(q['play']!);
        await r.response.redirect(
          Uri.parse('/new${q.containsKey('play') ? '/play' : path}'),
        );
        return;
      }
      final res = r.response;
      res.headers.contentType = ContentType.json;
      final data = switch (path) {
        '/new/play' => {
          'url': ['高清', './film.mp4', '标清', '../low/movie.m3u8'],
          'parse': 0,
        },
        '/new/board' => {
          'subjects': [
            {'title': '海风', 'cover': 'poster.jpg', 'banner': 'hero.jpg'},
          ],
        },
        '/new/video_detail' => {
          'data': {
            'vod_id': '1',
            'vod_name': '应用',
            'vod_play_list': [
              {
                'urls': [
                  {'name': '1', 'url': './ep.mp4'},
                ],
              },
            ],
          },
        },
        '/new/rule' => '<ul><li><a href="details/a">海风</a></li></ul>',
        _ => {
          'list': [
            {
              'vod_id': '1',
              'vod_name': '海风',
              'vod_pic': 'poster.jpg',
              'banner': 'hero.jpg',
              'vod_play_url': path.endsWith('remote')
                  ? r'正片$movie.m3u8'
                  : r'正片$movie.m3u8#花絮$./extra.mp4#无效$garbage#无效$file:///bad.mp4',
            },
          ],
        },
      };
      res.write(data is String ? data : jsonEncode(data));
      await res.close();
    });
    Future<J> item(String kind, String api, [J? ext]) async {
      final site = {'uid': kind, 'api': api, 'adapter': kind, 'ext': ?ext};
      return maps(
        (await box.fetch(site, ids: kind == 'rule' ? '' : '1'))['list'],
      ).single;
    }

    final cms = await item('cms', '$base/cms');
    expect(cms['vod_pic'], '$base/new/poster.jpg');
    expect(cms['banner'], '$base/new/hero.jpg');
    expect(lines(cms).single.episodes.map((e) => e.url), [
      '$base/new/movie.m3u8',
      '$base/new/extra.mp4',
    ]);
    final app = await item('appysv2', base);
    expect(lines(app).single.episodes.single.url, '$base/new/ep.mp4');
    final remote = await item('t4', '$base/remote');
    final route = lines(remote).single;
    final variants = <String, ResolvedMedia>{};
    final choice = await box.media(
      route.episodes.single,
      null,
      remote,
      route.name,
      qualities: variants,
    );
    expect(ids, ['movie.m3u8']);
    expect(choice.url, '$base/new/film.mp4');
    expect(variants['标清']!.url, '$base/low/movie.m3u8');
    final board = (await box.boards(
      '$base/board',
      '',
      RequestScope(),
    )).values.single.single;
    expect(board['vod_pic'], '$base/new/poster.jpg');
    expect(board['backdrop'], '$base/new/hero.jpg');
    final html = await item('rule', base, {
      'home': '/rule',
      'list': 'li',
      'link': 'a&&href',
      'name': 'a&&Text',
    });
    expect(html['vod_id'], '$base/new/details/a');
  });
  test('共享并发请求，强制刷新与清理缓存', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var calls = 0;
    server.listen((r) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      r.response.headers.contentType = ContentType.json;
      r.response.write(
        jsonEncode({
          'list': [
            {'vod_id': 1, 'vod_name': 'Test'},
          ],
        }),
      );
      await r.response.close();
    });
    final b = Box();
    final site = {'uid': 'x', 'api': 'http://127.0.0.1:${server.port}'};
    await Future.wait([b.fetch(site), b.fetch(site), b.fetch(site)]);
    expect(calls, 1);
    await b.fetch(site);
    expect(calls, 1);
    await b.fetch(site, force: true);
    expect(calls, 2);
    b.invalidate();
    await b.fetch(site);
    expect(calls, 3);
    await b.fetch(site, pg: 2);
    expect(calls, 4);
  });
  test('本地 HTTP 搜索、详情与解析', () async {
    final h = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => h.close(force: true));
    final base = 'http://127.0.0.1:${h.port}';
    h.listen((r) {
      final q = r.uri.queryParameters;
      r.response.headers.contentType = ContentType.json;
      r.response.write(
        jsonEncode(
          r.uri.path == '/parse'
              ? {'url': '$base/1.mp4'}
              : {
                  'list': [
                    {
                      'vod_id': q['ids'] ?? '1',
                      'vod_name': q['wd'] ?? '详情',
                      'vod_pic': '/pic',
                      'vod_play_url': '$base/1.mp4',
                    },
                  ],
                },
        ),
      );
      r.response.close();
    });
    final b = Box(), s = {'api': '$base/api'};
    final res = await b.fetch(s, wd: '中文');
    expect(res['list'][0]['vod_name'], '中文');
    expect(res['list'][0]['vod_pic'], '$base/pic');
    expect(
      lines((await b.fetch(s, ids: '1'))['list'][0]).single.episodes.single.url,
      '$base/1.mp4',
    );
    expect(
      await b.resolve('$base/page', {'url': '$base/parse?url='}),
      '$base/1.mp4',
    );
  });

  test('线路探测拒绝伪装成成功响应的网页和 JSON 错误', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      final resp = r.response;
      switch (r.uri.path) {
        case '/html':
          resp.headers.contentType = ContentType.html;
          resp.write('<html>error</html>');
        case '/json':
          resp.headers.contentType = ContentType.json;
          resp.write('{"error":"offline"}');
        case '/missing':
          resp.statusCode = 404;
        default:
          resp.headers.contentType = ContentType('video', 'mp2t');
          resp.add([0x47, 0x40, 0x30, 0x10]);
      }
      await resp.close();
    });
    final b = Box(), host = 'http://127.0.0.1:${server.port}';
    expect(await b.get('$host/stream', probe: true), '正常');
    await expectLater(b.get('$host/html', probe: true), throwsFormatException);
    await expectLater(b.get('$host/json', probe: true), throwsFormatException);
    await expectLater(
      b.get('$host/missing', probe: true),
      throwsA(isA<HttpException>()),
    );
  });
  test('AI 接口仅向本地桩提交 UTF-8 JSON，解析模板正确转义参数', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final host = 'http://127.0.0.1:${server.port}';
    final b = Box();
    final page = '$host/path?first=1&second=2';
    server.listen((r) async {
      r.response.headers.contentType = ContentType.json;
      if (r.method == 'POST') {
        final body = jsonDecode(await utf8.decoder.bind(r).join());
        r.response.write(
          jsonEncode({
            'ok':
                body['text'] == '无剧透' &&
                r.headers.value('authorization') == 'Bearer dummy',
          }),
        );
      } else {
        r.response.write(
          jsonEncode({
            'data': {
              'url': r.uri.queryParameters['url'] == page
                  ? '$host/media.mp4'
                  : '',
            },
          }),
        );
      }
      await r.response.close();
    });
    final res = jsonDecode(
      await b.get('$host/chat', post: {'text': '无剧透'}, token: 'dummy'),
    );
    expect(res['ok'], true);
    expect(
      await b.resolve(page, {'url': '$host/parse?url={url}'}),
      '$host/media.mp4',
    );
  });
  test('超时后可再次请求，不缓存失败结果', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var calls = 0;
    server.listen((r) async {
      if (++calls == 1) return;
      r.response.write('{"list":[]}');
      await r.response.close();
    });
    final b = Box()..data = {'timeout': 1};
    final site = {'uid': 'slow', 'api': 'http://127.0.0.1:${server.port}'};
    await expectLater(b.fetch(site), throwsA(isA<TimeoutException>()));
    expect((await b.fetch(site))['list'], isEmpty);
    expect(calls, 2);
  });

  test('只重试临时 GET 故障，不重复 POST 或 404', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String, int>{};
    server.listen((req) async {
      final path = req.uri.path;
      final count = seen[path] = (seen[path] ?? 0) + 1;
      await req.drain<void>();
      if (count == 1) req.response.statusCode = path == '/404' ? 404 : 503;
      req.response.write('ok');
      await req.response.close();
    });
    final b = Box(), host = 'http://127.0.0.1:${server.port}';
    expect(await b.get('$host/read'), 'ok');
    await expectLater(
      b.get('$host/post', post: {}),
      throwsA(isA<HttpException>()),
    );
    await expectLater(b.get('$host/404'), throwsA(isA<HttpException>()));
    expect(seen, {'/read': 2, '/post': 1, '/404': 1});
  });

  test('同源跳转保留鉴权，跨端口不传凭证，私有字段不接受站点覆盖', () async {
    final a = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final b = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => a.close(force: true));
    addTearDown(() => b.close(force: true));
    final root = 'http://127.0.0.1:${a.port}',
        other = 'http://127.0.0.1:${b.port}';
    final seen = <String>[];
    a.listen((r) async {
      await r.drain<void>();
      if (r.uri.path == '/api') {
        await r.response.redirect(Uri.parse('/here'));
      } else if (r.uri.path == '/here') {
        if (r.headers.value('x-token') == 'local') seen.add('same');
        await r.response.redirect(Uri.parse('$other/sub/item'));
      } else if (r.uri.path == '/logo' && r.headers.value('cookie') == 'v=1') {
        await r.response.redirect(Uri.parse('$other/logo.png'));
      } else if (r.uri.path == '/start') {
        await r.response.redirect(Uri.parse('$other/p/list'));
      } else {
        await r.response.redirect(Uri.parse('/loop'));
      }
    });
    b.listen((r) async {
      seen.add(r.uri.path);
      for (final name in ['authorization', 'cookie', 'x-token', 'referer']) {
        if (r.headers.value(name) != null) seen.add('leaked $name');
      }
      if (r.uri.path == '/logo.png') {
        r.response.add([9, 8, 7]);
      } else if (r.uri.path == '/p/list') {
        r.response.write('#EXTM3U\n#EXTINF:1,\nfirst.ts');
      } else if (r.uri.path == '/p/first.ts') {
        r.response.headers.contentType = ContentType('video', 'mp2t');
        r.response.add(List.filled(188, 71));
      } else {
        r.response.write(
          jsonEncode({
            'list': [
              {
                'vod_id': 'a',
                'vod_name': 'A',
                'vod_pic': 'poster.png',
                'folder': true,
                'site': {},
                'alternates': [{}],
                '_subject': {},
                'routeKey': 'xxx',
                'position': 40,
              },
              {'vod_id': {}, 'vod_name': 'B'},
            ],
          }),
        );
      }
      await r.response.close();
    });
    final box = Box();
    const private = {
      'X-Token': 'local',
      'Authorization': 'Bearer local',
      'Cookie': 'v=1',
      'Referer': 'https://private.invalid/',
    };
    final site = {'uid': 'local', 'api': '$root/api', 'headers': private};
    final v = maps((await box.fetch(site))['list']).single;
    expect(v, {
      'vod_id': 'a',
      'vod_name': 'A',
      'vod_pic': '$other/sub/poster.png',
      'site': site,
    });
    expect(
      (await box.probeMedia((url: '$root/start', headers: private))).bytes,
      188,
    );
    await expectLater(
      box.get('$root/api', post: {}, token: 'hidden'),
      throwsA(isA<HttpException>()),
    );
    await expectLater(
      box.get('$root/api', redirects: false),
      throwsA(isA<HttpException>()),
    );
    await expectLater(box.get('$root/loop'), throwsFormatException);
    expect(await box.artwork('$root/logo', private), [9, 8, 7]);
    expect(seen, ['same', '/sub/item', '/p/list', '/p/first.ts', '/logo.png']);
  });
}
