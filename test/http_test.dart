import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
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
}
