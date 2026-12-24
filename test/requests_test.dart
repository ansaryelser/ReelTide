import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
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
}
