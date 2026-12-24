import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:reeltide/main.dart';
import 'package:reeltide/core.dart';

/// Native-only smoke test. Use an isolated store and silent local test patterns.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final version = await registerPlayer();
  final dir = File(Platform.resolvedExecutable).parent.parent;
  if (!dir.uri.pathSegments.contains('build') ||
      !RegExp(r'reeltide-qa-[0-9a-f]{32}$').hasMatch(dir.path)) {
    throw StateError('Run tool/check-player.ps1 to create test fixtures');
  }
  final result = File('${dir.path}/check.txt')..writeAsStringSync('');
  void log(Object msg) =>
      result.writeAsStringSync('$msg\n', mode: FileMode.append, flush: true);
  Never fail(Object e) {
    log('FAIL $e');
    exit(1);
  }

  FlutterError.onError = (e) => fail(e.toString());
  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    fail('Invalid application version: $version');
  }
  log('OK version $version');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final files = {
    for (final f in dir.listSync().whereType<File>())
      if (RegExp(r'\.(m3u8|mp4|ts|m4s)$').hasMatch(f.path))
        f.uri.pathSegments.last: f.readAsBytesSync(),
  };
  server.listen((r) async {
    try {
      final name = r.uri.pathSegments.last;
      final resp = r.response;
      if (name == 'fixture') {
        resp.headers.contentType = ContentType.json;
        resp.write(
          jsonEncode({
            'class': [
              {'type_id': '1', 'type_name': '短片'},
            ],
            'list': [
              {
                'vod_id': '1',
                'vod_name': '测试帧',
                'vod_play_url':
                    '正片\$http://127.0.0.1:${server.port}/master.m3u8',
              },
            ],
          }),
        );
        await resp.close();
        return;
      }
      if (name == 'master.m3u8') {
        resp.headers.contentType = ContentType.parse(
          'application/vnd.apple.mpegurl',
        );
        resp.write(
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1100000,RESOLUTION=320x180\nvod.m3u8\n',
        );
        await resp.close();
        return;
      }
      final bytes = files[name];
      if (bytes == null) {
        resp.statusCode = 404;
        await resp.close();
        return;
      }
      resp.headers.contentType = ContentType.parse(
        name.endsWith('ts')
            ? 'video/mp2t'
            : name.endsWith('m3u8')
            ? 'application/vnd.apple.mpegurl'
            : 'video/mp4',
      );
      final hdr = r.headers.value('range');
      final start =
          int.tryParse(hdr?.split('=').last.split('-').first ?? '') ?? 0;
      if (hdr != null) {
        resp.statusCode = 206;
        resp.headers.set(
          'Content-Range',
          'bytes $start-${bytes.length - 1}/${bytes.length}',
        );
      }
      resp.headers.set('Accept-Ranges', 'bytes');
      resp.contentLength = bytes.length - start;
      resp.add(bytes.sublist(start));
      await resp.close();
    } on SocketException {
      /* Switching episodes closes the prior stream. */
    }
  });
  final origin = 'http://127.0.0.1:${server.port}';
  box.file = File('${dir.path}/check.json');
  final v = <String, dynamic>{
    'site': {'uid': 'fixture'},
    'vod_id': 'test',
    'vod_name': '本地原生回归',
  };
  final List<Line> source = [
    (
      name: 'MP4',
      episodes: [
        (name: '第01集', url: '$origin/test.mp4'),
        (name: '第02集', url: '$origin/test.mp4?second'),
      ],
    ),
    (
      name: 'HLS',
      episodes: [
        (name: 'EP1', url: '$origin/vod.m3u8'),
        (name: 'EP2', url: '$origin/vod.m3u8?second'),
      ],
    ),
  ];
  final key = GlobalKey<State<Watch>>();
  runApp(
    MaterialApp(
      home: Watch(key: key, video: v, lines: source),
    ),
  );
  await WidgetsBinding.instance.endOfFrame;
  final dynamic state = key.currentState;
  final Player player = state.player;
  final VideoController controller = state.controller;
  Future<void> until(
    String name,
    bool Function() check, {
    int seconds = 13,
  }) async {
    final watch = Stopwatch()..start();
    while (!check()) {
      if (watch.elapsed.inSeconds > seconds) {
        fail('$name timed out · ${state.error} · ${player.state.position}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    log('OK $name ${player.state.position}');
  }

  try {
    await controller.waitUntilFirstFrameRendered.timeout(
      const Duration(seconds: 12),
    );
    log('OK first frame');
    await until('MP4', () => player.state.position.inSeconds >= 3);
    await player.pause();
    await until(
      'pause saved',
      () => box.find('history', v)?['position'] != null,
    );
    final resume = box.find('history', v)!['position'];
    final dynamic view = state.viewKey.currentState;
    final position = player.state.position;
    final volume = player.state.volume;
    view.click(const Offset(90, 90));
    view.click(const Offset(92, 91));
    await until('double-click full screen', () => view.full == true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (player.state.playing) fail('double click resumed video');
    view.panelAt(1);
    await until('temporary panel', () => view.overlay == true);
    view.back();
    if (view.overlay == true || view.full != true) fail('panel back order');
    view.back();
    await until('return from full screen', () => view.full == false);
    await view.display('mini');
    await until('mini', () => view.mini == true);
    await Future<void>.delayed(const Duration(milliseconds: 550));
    await view.display('normal');
    await WidgetsBinding.instance.endOfFrame;
    if (!identical(player, state.player) ||
        player.state.position != position ||
        player.state.volume != volume ||
        player.state.playing) {
      fail('display change lost playback context');
    }
    log('OK display modes preserve player, progress, volume and pause');
    view.hold(true);
    await until('hold to speed up', () => player.state.rate == 2);
    view.hold(false);
    await until('release speed', () => player.state.rate == 1);
    final dynamic timed = view.textTracks;
    final subtitle = File(
      '${dir.path}/fixture.srt',
    )..writeAsStringSync('1\n00:00:00,000 --> 00:00:09,000\nLocal caption\n\n');
    await timed.setTrack(
      SubtitleTrack.uri(subtitle.uri.toString(), title: '本地字幕'),
      remember: true,
    );
    await until(
      'load subtitle',
      () => timed.external != null && player.state.tracks.subtitle.length > 2,
    );
    await timed.delay(100);
    final rawDelay = await (player.platform as NativePlayer).getProperty(
      'sub-delay',
    );
    if (double.tryParse(rawDelay) != 0.1) {
      fail('incorrect subtitle delay $rawDelay');
    }
    log('OK 100 ms subtitle offset');
    await timed.add('本地', '<i><d p="1,1,25,16777215">海风</d></i>', () => true);
    view.panelAt(3);
    await WidgetsBinding.instance.endOfFrame;
    await until(
      'comment overlay',
      () => timed.enabled == true && timed.shown.length == 1,
    );
    view.panelAt(2);
    await WidgetsBinding.instance.endOfFrame;
    state.switchLine(1);
    await until(
      'paused line ready',
      () =>
          state.line == 1 &&
          state.ready &&
          !player.state.playing &&
          state.userPaused,
    );
    await state.resumeForUser();
    await until(
      'HLS resume',
      () =>
          state.line == 1 &&
          state.started &&
          player.state.position.inSeconds >= resume,
    );
    await player.setRate(1.5);
    await until(
      'auto-next',
      () =>
          state.index == 1 &&
          state.started &&
          player.state.position.inSeconds >= 1,
    );
    await player.pause();
    if (timed.shown.isNotEmpty || timed.external != null) {
      fail('stale tracks after episode switch');
    }
    await until(
      'next saved',
      () => box.find('history', v)?['episode'] == 'EP2',
    );
    await state.open(0, 0, restart: true);
    await until(
      'restart',
      () =>
          state.line == 0 &&
          state.started &&
          player.state.position.inSeconds == 1,
    );
    state.open(0, 1);
    state.open(1, 0);
    state.open(0, 0);
    await until(
      'rapid switches',
      () =>
          state.line == 0 &&
          state.index == 0 &&
          state.started &&
          player.state.position.inSeconds > 0,
    );
    box.data['auto'] = false;
    await player.seek(const Duration(seconds: 9));
    await until(
      'auto-next disabled',
      () => player.state.completed && state.index == 0,
    );
    state.switchLine(-1);
    source.add((
      name: '缺集',
      episodes: [(name: '第09集', url: '$origin/test.mp4')],
    ));
    source.add((
      name: '坏源',
      episodes: [(name: '第02集', url: '$origin/404.mp4')],
    ));
    state.open(3, 0, resume: 3);
    await state.pauseForUser();
    await Future<void>.delayed(const Duration(milliseconds: 950));
    if (state.line != 3 ||
        player.state.playing ||
        state.opening ||
        state.started ||
        !state.userPaused) {
      fail('a pending request resumed after pause');
    }
    log('OK pausing during startup suppresses late open');
    view.toggle();
    await until(
      'VOD same episode recovery',
      () =>
          state.line < 2 &&
          state.index == 1 &&
          state.started &&
          player.state.position.inSeconds >= 3,
      seconds: 30,
    );
    state.switchLine(2);
    if (state.line == 2) fail('switched to unrelated episode');
    state.switchLine(state.line as int);
    await state.open(3, 0);
    await until(
      'manual line stays pinned',
      () => state.line == 3 && state.error != '',
      seconds: 28,
    );
    state.switchLine(-1);
    await until(
      'automatic recovery restored',
      () => state.line < 2 && state.index == 1 && state.started,
      seconds: 30,
    );
    box.data.addAll({'auto': true, 'skip': true, 'intro': 2, 'outro': 2});
    await state.open(0, 0, resume: 0);
    await until(
      'skip intro',
      () => state.started && player.state.position.inSeconds >= 2,
    );
    await until('next address prepared', () => state.nextMedia != null);
    await player.seek(const Duration(seconds: 8));
    await until(
      'skip closing credits',
      () => state.index == 1 && state.started,
    );
    state.open(3, 0);
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await state.open(0, 0, restart: true);
    await until(
      'pending retry ignored',
      () =>
          state.line == 0 &&
          state.index == 0 &&
          state.started &&
          player.state.position.inSeconds >= 2,
    );
    await player.pause();
    box.data.addAll({'auto': false, 'align': true, 'skip': false});
    source.add((
      name: '延长片头',
      episodes: [(name: 'EP01', url: '$origin/offset.mp4')],
    ));
    final reference = player.state.position.inMilliseconds;
    state.switchLine(source.length - 1);
    await until(
      'paused aligned stream',
      () =>
          state.line == source.length - 1 &&
          state.ready &&
          !player.state.playing &&
          state.userPaused,
    );
    view.toggle();
    await until(
      'offset stream',
      () => state.line == source.length - 1 && state.started,
    );
    final delta = state.alignmentMs as int;
    log('timeline offset $delta ms, reference $reference ms');
    if ((delta - 2000).abs() > 180 ||
        (player.state.position.inMilliseconds - reference - 2000).abs() > 800) {
      fail('timeline alignment mismatch');
    }
    state.changeSpeed(1.75);
    await until('rate selected', () => player.state.rate == 1.75);
    source.add((
      name: '清晰度',
      episodes: [(name: 'EP01', url: '$origin/master.m3u8')],
    ));
    await state.open(source.length - 1, 0, restart: true);
    await until(
      'master playlist',
      () => state.started && state.line == source.length - 1,
    );
    await state.readQuality();
    if (state.variants.length != 2) {
      fail('no quality selection');
    }
    await state.pauseForUser();
    state.chooseQuality('180p · 1100 kb/s');
    await until(
      'paused quality ready',
      () => state.ready && !player.state.playing && state.userPaused,
    );
    view.toggle();
    await until(
      'select variant',
      () => state.started && state.url == '$origin/vod.m3u8',
    );
    final sample = await decodeProbe(
      (url: '$origin/test.mp4', headers: {}),
      scope: RequestScope(),
      preview: true,
    );
    if (sample.width != 320 ||
        sample.preview == null ||
        sample.preview!.isEmpty) {
      fail('empty preview');
    }
    log('OK muted preview ${sample.width}x${sample.height}');
    final audit = SiteAudit(box, {'uid': 'check', 'api': '$origin/fixture'});
    await audit.run(
      scope: RequestScope(),
      decoder: (media, scope) async {
        final result = await decodeProbe(media, scope: scope);
        return (width: result.width, height: result.height);
      },
    );
    if (audit.failed || audit.result(AuditStep.decode).state != AuditState.ok) {
      fail(auditExport([audit]));
    }
    log('OK diagnostics · ${audit.result(AuditStep.decode).message}');
    final dirLive = readPlaylist(
      '频道, $origin/404.m3u8#$origin/vod.m3u8\n备用,$origin/test.mp4',
    );
    final stations = dirLive.stations.values.toList();
    final tuner = LiveTuner(stations, stations.first, dirLive, {}, {});
    final liveKey = GlobalKey<State<Watch>>();
    runApp(
      MaterialApp(
        home: Watch(
          key: liveKey,
          channel: '故障转移回归',
          tuner: tuner,
          lines: [
            (name: '无效线路', episodes: [(name: '频道', url: '$origin/404.m3u8')]),
            (name: '备用线路', episodes: [(name: '频道', url: '$origin/vod.m3u8')]),
          ],
        ),
      ),
    );
    await WidgetsBinding.instance.endOfFrame;
    final dynamic live = liveKey.currentState;
    if (live == null) fail('missing live widget');
    await until(
      'live failover',
      () => live.line == 1 && live.started,
      seconds: 17,
    );
    final Player stream = live.player;
    await (live.controller as VideoController).waitUntilFirstFrameRendered
        .timeout(const Duration(seconds: 5));
    if (stream.state.width == null) fail('live video has no width');
    log('OK live output ${stream.state.width} x ${stream.state.height}');
    live.tune(stations.last);
    await until(
      'change channel',
      () => live.started && live.channelName == '备用' && live.line == 0,
    );
    live.viewKey.currentState.skip(-1);
    await until(
      'previous channel',
      () => live.started && live.channelName == '频道' && live.line == 1,
      seconds: 17,
    );
    final savedFiles = await dir.createTemp('offline-');
    final previousHistory = jsonEncode(box.data['history']);
    for (final path in ['test.mp4', 'master.m3u8', 'fragmented.m3u8']) {
      final scope = RequestScope();
      final plan = await box.prepareSave((
        url: '$origin/$path',
        headers: {},
      ), scope);
      final dest = File('${savedFiles.path}/样片 - $path.${plan.extension}');
      final bytes = await box.saveMedia(plan, dest, scope);
      scope.cancel();
      if (bytes == 0 || !await dest.exists()) fail('missing saved file');
      final target = GlobalKey<State<Watch>>();
      runApp(MaterialApp(home: Watch.file(dest, key: target)));
      await WidgetsBinding.instance.endOfFrame;
      final dynamic fileState = target.currentState;
      await until(
        'offline $path → ${plan.extension}',
        () =>
            fileState.started &&
            fileState.player.state.position.inMilliseconds > 300,
      );
      final Player reader = fileState.player;
      if (reader.state.width != 320 || reader.state.duration.inSeconds < 8) {
        fail('incomplete offline media $path');
      }
      fileState.save();
      if (jsonEncode(box.data['history']) != previousHistory) {
        fail('local file path entered history');
      }
      await reader.stop();
    }
    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame;
    await savedFiles.delete(recursive: true);
    log('PASS');
    await server.close(force: true);
    exit(0);
  } catch (e, stack) {
    fail('$e\n$stack');
  }
}
