import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';
import 'package:reeltide/main.dart' show SaveQueue, SaveState;

void main() {
  late HttpServer server, cdn;
  late String origin;
  late Directory dir;
  late Box box;
  late Completer<void> started;
  late List<String?> received;
  late List<int> ts;
  late bool corrupt;
  ResolvedMedia media(String path) => (
    url: '$origin/$path',
    headers: {'Authorization': 'only-at-origin', 'Cookie': 'token=1234'},
  );
  File destination(String name) => File('${dir.path}/$name');
  setUp(() async {
    started = Completer();
    received = [];
    corrupt = false;
    dir = await Directory.systemTemp.createTemp();
    box = Box();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    cdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    ts = [
      for (int i = 0; i < 4; i++) ...[71, ...List.filled(187, i)],
    ];
    cdn.listen((r) async {
      received.addAll([
        r.headers.value('authorization'),
        r.headers.value('cookie'),
      ]);
      r.response.add(ts);
      await r.response.close();
    });
    server.listen((req) async {
      try {
        final res = req.response;
        if (req.headers.value('authorization') != 'only-at-origin') {
          res.statusCode = 403;
          await res.close();
          return;
        }
        switch (req.uri.path) {
          case '/master.m3u8':
            res.write(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100000\nsub/vod.m3u8',
            );
          case '/sub/vod.m3u8':
            res.write(
              '#EXTM3U\n#EXTINF:2,\n#EXT-X-BYTERANGE:376@0\nstream.ts\n#EXTINF:2,\n#EXT-X-BYTERANGE:376\nstream.ts\n#EXTINF:4,\nhttp://127.0.0.1:${cdn.port}/out.ts\n#EXT-X-ENDLIST\n',
            );
          case '/sub/stream.ts':
            final range = req.headers.value('range')!;
            if (corrupt) {
              res.statusCode = 410;
              break;
            }
            final start = range == 'bytes=0-375' ? 0 : 376;
            res.statusCode = 206;
            res.headers.set('Content-Range', 'bytes $start-${start + 375}/752');
            res.add(ts.sublist(start, start + 376));
          case '/media.mp4':
            res.headers.contentType = ContentType.parse('video/mp4');
            res.contentLength = ts.length;
            res.add(ts);
          case '/go':
            res.statusCode = 302;
            res.headers.set('location', 'media.mp4');
          case '/blocked.mp4':
            res.write('<html>401 denied</html>');
          case '/slow.mp4':
            res.add(ts);
            await res.flush();
            if (!started.isCompleted) started.complete();
            return;
          default:
            res.statusCode = 404;
        }
        await res.close();
      } on SocketException {
        // A bounded inspection can close the response early.
      }
    });
  });
  tearDown(() async {
    await server.close(force: true);
    await cdn.close(force: true);
    await dir.delete(recursive: true);
  });

  test('保存 HLS 主表、相对路径和字节范围，多个分片有序拼接且不向其他源转交凭据', () async {
    final scope = RequestScope();
    final plan = await box.prepareSave(media('master.m3u8'), scope);
    expect(plan.parts.length, 3);
    expect(plan.extension, 'ts');
    expect(plan.parts[1].window, (start: 376, length: 376));
    final file = destination('clip.ts');
    final changes = <SaveProgress>[];
    final size = await box.saveMedia(plan, file, scope, progress: changes.add);
    expect(size, ts.length * 2);
    expect(changes.last.fraction, 1);
    expect(changes.last.completed, 3);
    expect(await file.readAsBytes(), [...ts, ...ts]);
    expect(received, [null, null]);
    expect(dir.listSync(), hasLength(1));
  });
  test('直播、加密、空列表、缺失区间和不连续封装会明确拒绝', () {
    for (final part in [
      '#EXTINF:1,\ns.ts',
      '#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF:1,\ns.ts\n#EXT-X-ENDLIST',
      '#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES\n#EXTINF:1,\ns.ts\n#EXT-X-ENDLIST',
      '#EXT-X-DISCONTINUITY\n#EXTINF:1,\ns.ts\n#EXT-X-ENDLIST',
      '#EXT-X-ENDLIST',
      '#EXTINF:1,\n#EXT-X-BYTERANGE:188\ns.ts\n#EXT-X-ENDLIST',
      '#EXTINF:1,\nfile:///private.ts\n#EXT-X-ENDLIST',
    ]) {
      expect(
        () => vodPlaylist(media('two.m3u8'), origin, '#EXTM3U\n$part'),
        throwsFormatException,
        reason: part,
      );
    }
    final mp4 = vodPlaylist(
      media('a.m3u8'),
      origin,
      '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:2,\n1.m4s\n#EXT-X-ENDLIST',
    );
    expect(mp4.extension, 'mp4');
    expect(mp4.parts.first.init, isTrue);
  });

  test('文件已存在或传输过程中有同名文件时都保留原件', () async {
    final scope = RequestScope();
    final plan = await box.prepareSave(media('go'), scope);
    final file = destination('exists.mp4');
    await file.writeAsString('OLD');
    await expectLater(box.saveMedia(plan, file, scope), throwsFormatException);
    expect(await file.readAsString(), 'OLD');
    final same = destination('race.mp4');
    await expectLater(
      box.saveMedia(
        plan,
        same,
        scope,
        progress: (_) => same.writeAsStringSync('original'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await same.readAsString(), 'original');
    expect(dir.listSync(), hasLength(2));
    await expectLater(
      box.saveMedia(plan, destination('video.exe'), scope),
      throwsFormatException,
    );
  });

  test('响应异常、地址过期与主动取消不会留下临时文件', () async {
    final scope = RequestScope();
    await expectLater(
      box.prepareSave(media('blocked.mp4'), scope),
      throwsFormatException,
    );
    final plan = await box.prepareSave(media('master.m3u8'), scope);
    corrupt = true;
    await expectLater(
      box.saveMedia(plan, destination('broken.ts'), scope),
      throwsA(isA<HttpException>()),
    );
    final m = media('slow.mp4');
    final pending = box.saveMedia(
      SavePlan(m, [MediaPart(m.url)], 'mp4'),
      destination('aborted.mp4'),
      scope,
    );
    final result = expectLater(pending, throwsA(isA<RequestCancelled>()));
    await started.future;
    scope.cancel();
    await result.timeout(const Duration(seconds: 3));
    expect(dir.listSync(), isEmpty);
  });

  test('后台保存至多两个任务并行，撤销队列不碰已完成文件', () async {
    final q = SaveQueue();
    final plan = await box.prepareSave(media('media.mp4'), RequestScope());
    final first = q.start('片段', destination('complete.mp4'), plan);
    await first.finished.future;
    expect(first.state, SaveState.done);
    expect(first.plan, isNull);
    final slow = media('slow.mp4');
    final pending = SavePlan(slow, [MediaPart(slow.url)], 'mp4');
    for (int i = 0; i < 4; i++) {
      q.start('片段 $i', destination('clip$i.mp4'), pending);
    }
    expect(q.active, 2);
    expect(q.tasks.last.state, SaveState.waiting);
    await started.future;
    await q.cancelAll().timeout(const Duration(seconds: 4));
    expect(
      q.tasks.skip(1).every((t) => t.state == SaveState.cancelled),
      isTrue,
    );
    expect(dir.listSync(), hasLength(1));
    expect(await first.file.readAsBytes(), ts);
    q.dispose();
  });
  test('分享仅用可见标题、年份和进度，清理文件名和危险字符', () {
    final v = {
      'vod_name': '十里',
      'vod_year': '2024',
      'site': {'token': 'PRIVATE'},
      'url': 'https://private.invalid',
    };
    expect(shareText(v, '第3集', 123), '《十里》  ·  2024  ·  第3集  ·  0:02:03');
    expect(
      shareText(v, 'https://example.invalid?token=abc', 0),
      isNot(contains('token')),
    );
    expect(mediaFilename('CON', 'ts'), '_CON.ts');
    expect(mediaFilename('a:/b\\c*d.e', 'mp4'), 'a b c d.e.mp4');
  });
}
