import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

class _ClosingClient extends Fake implements HttpClient {
  final void Function() finish;
  int closes = 0;
  _ClosingClient(this.finish);
  @override
  void close({bool force = false}) {
    if (++closes == 1) finish();
  }
}

void main() {
  test('关闭客户端同步触发完成回调时，释放与取消不会重入或漏掉其他连接', () {
    final scope = RequestScope();
    final clients = <_ClosingClient>[];
    var callbacks = 0;
    HttpOverrides.runZoned(
      () {
        scope.listen(() {
          callbacks++;
          scope.cancel();
        });
        for (int i = 0; i < 4; i++) {
          scope.client();
        }
        scope.release(clients.first);
        scope.cancel();
        scope.cancel();
        scope.release(clients.last);
      },
      createHttpClient: (_) {
        late final _ClosingClient value;
        value = _ClosingClient(() => scope.release(value));
        clients.add(value);
        return value;
      },
    );
    expect(clients.map((e) => e.closes), [1, 1, 1, 1]);
    expect(callbacks, 1);
  });

  late HttpServer server;
  late String origin;
  late Box box;
  late Completer<void> requested;
  late List<String> hits;
  setUp(() async {
    hits = [];
    requested = Completer();
    box = Box();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final r = request.response, path = request.uri.path;
      hits.add(path);
      r.headers.contentType = ContentType.binary;
      switch (path) {
        case '/hang':
          if (!requested.isCompleted) requested.complete();
          return;
        case '/master':
          r.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=4000\nvod/list.m3u8');
        case '/vod/list.m3u8':
          r.write('#EXTM3U\n#EXTINF:3,\nitem.ts');
        case '/vod/item.ts':
          if (request.headers.value('X-Token') != 'fixture') {
            r.statusCode = 403;
          } else {
            r.add(List.filled(188, 71));
          }
        case '/loop':
          r.write('#EXTM3U\nloop');
        case '/empty':
          r.statusCode = 200;
        case '/error':
          r.write('<HTML>Not a video. Try again</HTML>');
        default:
          r.write('{"list":[]}');
      }
      await r.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
  });
  test(
    'HLS check confirms that an actual media segment is reachable',
    () async {
      final info = await box.probeMedia((
        url: '$origin/master',
        headers: {'X-Token': 'fixture'},
      ));
      expect(info.playlists, 2);
      expect(info.type, 'HLS');
      expect(info.bytes, 188);
      expect(hits, ['/master', '/vod/list.m3u8', '/vod/item.ts']);
      await expectLater(
        box.probeMedia((url: '$origin/master', headers: {})),
        throwsA(isA<HttpException>()),
      );
    },
  );
  test(
    'empty body, HTML error, circular manifest and deadline all fail',
    () async {
      for (final path in ['empty', 'loop', 'error']) {
        await expectLater(
          box.probeMedia((url: '$origin/$path', headers: {})),
          throwsA(isA<FormatException>()),
        );
      }
      await expectLater(
        box.probeMedia((
          url: '$origin/hang',
          headers: {},
        ), limit: const Duration(milliseconds: 400)),
        throwsA(isA<TimeoutException>()),
      );
    },
  );
  test(
    'a cancelled run aborts the client, does not cache and does not cancel other clients',
    () async {
      final scope = RequestScope();
      final future = box.fetch({
        'api': '$origin/hang',
        'uid': '1',
      }, scope: scope);
      final done = expectLater(future, throwsA(isA<RequestCancelled>()));
      await requested.future;
      scope.cancel();
      await done.timeout(const Duration(seconds: 2));
      expect(box.cachedCount, 0);
      await expectLater(
        box.get('$origin/other', scope: scope),
        throwsA(isA<RequestCancelled>()),
      );
      await box.fetch({'api': '$origin/other', 'uid': '2'});
      expect(box.cachedCount, 1);
      expect(hits, ['/hang', '/other']);
    },
  );

  test('停用站点仅取消对应请求，旧页面不能复用该站授权或影片缓存', () async {
    box.data = {
      'sources': [
        {
          'path': 'fixture',
          'sites': [
            {'api': '$origin/hang', 'name': '等待', 'key': 'a'},
            {'api': '$origin/other', 'name': '正常', 'key': 'b'},
          ],
        },
      ],
    };
    final first = box.enabled.first, other = box.enabled.last;
    final scope = RequestScope();
    expect(identical(box.enabled, box.enabled), isTrue);
    final slow = box.fetch(first, scope: scope);
    final failed = expectLater(slow, throwsA(isA<RequestCancelled>()));
    await requested.future;
    box.data['disabled'] = [first['uid']];
    box.invalidate();
    await failed.timeout(const Duration(seconds: 2));
    expect(scope.cancelled, isFalse);
    expect(box.enabled.single['uid'], other['uid']);
    expect(box.sections.single['site']['uid'], other['uid']);
    expect((await box.fetch(other, scope: scope))['list'], isEmpty);
    await expectLater(box.fetch(first), throwsFormatException);
    await expectLater(
      box.media(
        (name: '第一集', url: '$origin/file'),
        null,
        {'site': first},
        '线路',
      ),
      throwsFormatException,
    );
    box.data['sources'][0]['sites'][1]['api'] = '$origin/new';
    box.invalidate();
    await expectLater(box.fetch(other), throwsFormatException);
    expect((await box.fetch(box.enabled.single))['list'], isEmpty);
    expect(hits, ['/hang', '/other', '/new']);
    scope.cancel();
  });
}
