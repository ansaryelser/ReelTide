import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  late Box box;
  late SiteAudit site;
  late HttpServer server;
  late String origin;
  late List<String> requests;
  late String error;
  late Completer<void> waiting;
  const secret = 'privateSentinel';
  setUp(() async {
    waiting = Completer();
    error = '';
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    box = Box()
      ..data = {
        'mySites': [
          {
            'key': secret,
            'name': secret,
            'api': '$origin/$secret?token=$secret',
            'header': {'Cookie': secret},
          },
        ],
        'timeout': 1,
        'history': [
          {'private': secret},
        ],
      };
    site = SiteAudit(box, box.enabled.single);
    server.listen((req) async {
      final res = req.response;
      final p = req.uri.queryParameters;
      final path = req.uri.path;
      if (path == '/segment') {
        requests.add('segment');
        res.headers.contentType = ContentType.binary;
        if (error == 'expired') {
          res.statusCode = 403;
          res.write(secret);
        } else if (error != 'bytes') {
          res.add(List.filled(188, 71));
        }
      } else if (path == '/index.m3u8') {
        requests.add('manifest');
        res.write('#EXTM3U\n#EXTINF:3,\nsegment?key=$secret');
      } else {
        final kind = p.containsKey('wd')
            ? 'search'
            : p.containsKey('t')
            ? 'category'
            : p.containsKey('ids')
            ? 'detail'
            : 'home';
        requests.add(kind);
        if (kind == 'detail' && error == 'hang') {
          if (!waiting.isCompleted) waiting.complete();
          return;
        }
        if (kind == 'category') expect(p['t'], '40');
        res.headers.contentType = ContentType.json;
        final item = {
          'vod_id': '1',
          'vod_name': secret,
          'vod_play_url': error == 'missing'
              ? ''
              : '第1集\$$origin/index.m3u8?token=$secret',
        };
        res.write(
          jsonEncode(
            error == 'reported'
                ? {'code': -1, 'msg': secret}
                : {
                    'list': error == 'empty' || error == kind ? [] : [item],
                    'class': [
                      {'type_name': secret, 'type_id': 40},
                    ],
                  },
          ),
        );
      }
      await res.close();
    });
    addTearDown(() => server.close(force: true));
  });
  Future<FrameSize> good(ResolvedMedia _, RequestScope scope) async =>
      (width: 720, height: 480);

  test('七阶段使用独立会话并匿名化取样结果，重试不碰正常浏览的缓存', () async {
    await box.fetch(site.site);
    requests.clear();
    await site.run(scope: RequestScope(), query: secret, decoder: good);
    expect(requests, [
      'search',
      'home',
      'category',
      'detail',
      'manifest',
      'segment',
    ]);
    expect(site.results.values.every((s) => s.state == AuditState.ok), isTrue);
    expect(site.result(AuditStep.transfer).requests.last.bytes, 188);
    expect(site.result(AuditStep.transfer).message, contains('HLS'));
    expect(site.result(AuditStep.decode).message, contains('720'));
    final export = auditExport([site]);
    for (final s in [
      secret,
      origin,
      'token',
      'Cookie',
      '?key=',
      '127.0.0.1',
      'm3u8',
    ]) {
      expect(export, isNot(contains(s)));
    }
    expect(box.cachedCount, 1);
    expect(box.data['history'], hasLength(1));
    requests.clear();
    await site.run(scope: RequestScope(), only: AuditStep.transfer);
    expect(requests, ['manifest', 'segment']);
    expect(site.result(AuditStep.decode).state, AuditState.pending);
    await site.run(scope: RequestScope(), resume: true, decoder: good);
    expect(site.result(AuditStep.decode).state, AuditState.ok);
    expect(requests, ['manifest', 'segment']);
    await box.fetch(site.site);
    expect(requests, ['manifest', 'segment']);
  });

  test('带凭据的服务端错误、空列表、搜索未命中、详情无资源与过期媒体均分开记录', () async {
    for (final failure in [
      'reported',
      'empty',
      'search',
      'detail',
      'missing',
      'expired',
      'bytes',
    ]) {
      error = failure;
      requests.clear();
      await site.run(scope: RequestScope(), decoder: good);
      expect(site.failed, isTrue, reason: error);
      expect(auditExport([site]), isNot(contains(secret)));
      if (error == 'reported' || error == 'empty') {
        expect(requests, isNot(contains('detail')));
      } else if (error == 'search') {
        expect(site.result(AuditStep.search).state, AuditState.failed);
        expect(site.result(AuditStep.decode).state, AuditState.ok);
      } else if (error == 'missing' || error == 'detail') {
        expect(site.result(AuditStep.detail).state, AuditState.failed);
        expect(site.result(AuditStep.resolve).state, AuditState.skipped);
      } else {
        expect(site.result(AuditStep.resolve).state, AuditState.ok);
        expect(site.result(AuditStep.transfer).state, AuditState.failed);
        expect(site.result(AuditStep.decode).state, AuditState.skipped);
        if (error == 'expired') {
          expect(site.result(AuditStep.transfer).message, contains('403'));
        }
      }
    }
  });
  test('媒体响应正常不能代替出画，跳过解码或报错时不能标为已通过', () async {
    await site.run(scope: RequestScope());
    expect(site.result(AuditStep.decode).state, AuditState.skipped);
    await site.run(
      scope: RequestScope(),
      only: AuditStep.decode,
      decoder: (_, _) async => throw Exception(secret),
    );
    expect(site.result(AuditStep.decode).state, AuditState.failed);
    expect(auditExport([site]), isNot(contains(secret)));
    await site.run(
      scope: RequestScope(),
      only: AuditStep.decode,
      decoder: (_, _) async => (width: 0, height: 0),
    );
    expect(site.result(AuditStep.decode).state, AuditState.failed);
    await site.run(scope: RequestScope(), only: AuditStep.detail);
    expect(site.result(AuditStep.resolve).state, AuditState.pending);
    expect(site.result(AuditStep.transfer).state, AuditState.pending);
    expect(site.result(AuditStep.decode).state, AuditState.pending);
  });
  test('详情超时后仅重试详情，继续完成下游检查', () async {
    error = 'hang';
    await site.run(scope: RequestScope());
    expect(site.result(AuditStep.detail).message, contains('超时'));
    error = '';
    requests.clear();
    await site.run(scope: RequestScope(), only: AuditStep.detail);
    expect(requests, ['detail']);
    await site.run(scope: RequestScope(), resume: true, decoder: good);
    expect(site.failed, isFalse);
    expect(requests, ['detail', 'manifest', 'segment']);
  });
  test('停止后主动释放连接，禁止后续请求', () async {
    error = 'hang';
    box.data['timeout'] = 40;
    final scope = RequestScope();
    final running = site.run(scope: scope);
    await waiting.future;
    scope.cancel();
    await running.timeout(const Duration(seconds: 2));
    expect(site.result(AuditStep.detail).state, AuditState.cancelled);
    expect(site.result(AuditStep.resolve).state, AuditState.pending);
    expect(requests.last, 'detail');
  });
}
