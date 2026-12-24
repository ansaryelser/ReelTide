import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';
import '../tool/bridge/runner.dart';
import '../tool/bridge/server.dart';

class _Provider extends LocalProvider {
  final log = <String>[];
  final waiting = Completer<void>();
  final cancelled = Completer<void>();
  _Provider() : super(File('test.mjs').absolute, Directory.current);
  @override
  String get revision => 'demo-v1';
  @override
  Future<void> approve() async {}
  @override
  Future<void> check() async {}
  @override
  Future<Json> call(String method, Json params, {Future<void>? cancel}) async {
    log.add(jsonEncode([method, params]));
    if (params['keyword'] == 'hang') {
      waiting.complete();
      await cancel;
      cancelled.complete();
      throw const BridgeError('cancelled');
    }
    if (method == 'play') {
      return {
        'url': 'https://video.invalid/entry.mp4',
        'header': {'User-Agent': 'local-sample'},
        'parse': 0,
      };
    }
    return {
      'class': [
        {'type_name': '影片', 'type_id': '2'},
      ],
      'list': [
        {
          'vod_name': '浮光',
          'vod_id': 'A',
          'vod_pic': 'https://example.invalid/p.png',
          if (method == 'detail') ...{
            'vod_play_from': '原画',
            'vod_play_url': r'正片$opaque-id',
          },
        },
      ],
    };
  }
}

void main() {
  late _Provider provider;
  late DeviceServer server;
  late Box box;
  late String address, secret;
  const key = 'DO-NOT-SEND-THIS';
  setUp(() async {
    provider = _Provider();
    var n = 0;
    server = DeviceServer(
      provider,
      '示例',
      () => secret = 'pair-secret-proof-${++n}',
    );
    await server.start(InternetAddress.loopbackIPv4, 0);
    address = '127.0.0.1:${server.port}';
    box = Box()
      ..data = {
        'sources': [
          {
            'path': key,
            'sites': [
              {
                'type': 3,
                'key': 'provider',
                'name': '本机',
                'api': 'csp_Demo',
                'ext': 'https://host.invalid/?token=$key',
                '_paired': true,
              },
            ],
            'headers': [
              {
                'host': '127.0.0.1',
                'header': {'Authorization': '$key-NEVER'},
              },
            ],
          },
        ],
      };
  });
  tearDown(() async {
    for (final d in box.devices) {
      await box.unpairDevice(d);
    }
    await server.close();
  });
  for (final scheme in ['http', 'ws']) {
    test('$scheme 绑定只提供受控参数，令牌不落盘，撤销后旧站点和旧缓存失效', () async {
      final url = '$scheme://$address';
      final code = secret;
      expect(box.enabled, isEmpty);
      final grant = await box.pairDevice(
        url,
        code,
        bind: box.sites.single,
        searchable: true,
      );
      expect(secret, isNot(code));
      await expectLater(box.pairDevice(url, code), throwsA(isA<Exception>()));
      final site = box.enabled.single;
      expect(classify(site), SiteKind.paired);
      expect(box.sections, isEmpty);
      expect(usesPlayApi(site), isTrue);
      expect(searchSites([site], SearchRange.all, ''), hasLength(1));
      await box.fetch(site);
      await box.fetch(site, t: '2', pg: 3);
      final item = maps((await box.fetch(site, wd: '浮光'))['list']).single;
      final detail = await box.details(item);
      final line = lines(detail).single;
      expect(line.episodes.single.url, 'opaque-id');
      final play = await box.media(
        line.episodes.first,
        null,
        detail,
        line.name,
      );
      expect(play.url, 'https://video.invalid/entry.mp4');
      expect(play.headers['User-Agent'], 'local-sample');
      expect(provider.log.last, contains('opaque-id'));
      expect(provider.log.join(), isNot(contains(key)));
      expect(provider.log.join(), isNot(contains(code)));
      expect(jsonEncode(libraryEntry(detail)), isNot(contains(code)));
      expect(jsonEncode(box.data), isNot(contains(code)));
      expect(box.cachedCount, greaterThan(0));
      await box.reloadDevice(grant, RequestScope());
      expect(box.cachedCount, 0);
      await box.unpairDevice(grant);
      expect(box.devices, isEmpty);
      expect(box.enabled, isEmpty);
      await expectLater(box.fetch(site), throwsFormatException);
      await expectLater(
        box.media(line.episodes.first, null, detail, line.name),
        throwsFormatException,
      );
    });
  }
  test('独立设备默认不参与搜索或推荐，除非使用者选中', () async {
    final original = jsonEncode(box.data);
    final g = await box.pairDevice('http://$address', secret);
    expect(box.enabled, hasLength(1));
    expect(searchSites(box.enabled, SearchRange.all, ''), isEmpty);
    expect(box.sections, isEmpty);
    expect(jsonEncode(box.data), original);
    await box.unpairDevice(g);
    await box.pairDevice(
      'ws://$address',
      secret,
      addHome: true,
      searchable: true,
    );
    expect(box.sections, hasLength(1));
    expect(searchSites(box.enabled, SearchRange.all, ''), hasLength(1));
    expect(jsonEncode(box.data), original);
  });
  test('站点变更自动撤销旧授权，导入的布尔值无法构造有效绑定', () async {
    final grant = await box.pairDevice(
      'http://$address',
      secret,
      bind: box.sites.single,
    );
    final s = box.enabled.single;
    box.data['sources'][0]['sites'][0]['ext'] = 'changed';
    box.invalidate();
    expect(box.enabled, isEmpty);
    expect(grant.active, isFalse);
    await expectLater(box.fetch(s), throwsFormatException);
    expect(provider.log, isEmpty);
  });
  test('配对不跟随重定向，HTTP 和 WebSocket 授权不会传给另一个服务', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final front = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await front.close(force: true);
      await other.close(force: true);
    });
    var hits = 0;
    other.listen((r) {
      hits++;
      r.response.close();
    });
    front.listen((r) async {
      r.response.statusCode = 302;
      r.response.headers.set('location', 'http://127.0.0.1:${other.port}/v1');
      await r.response.close();
    });
    for (final scheme in ['http', 'ws']) {
      await expectLater(
        box.pairDevice('$scheme://127.0.0.1:${front.port}', secret),
        throwsA(isA<Exception>()),
      );
    }
    expect(hits, 0);
  });
  test('拒绝非回环的明文、带凭据或含令牌的设备地址', () {
    for (final url in [
      'http://192.168.1.1',
      'ws://example.invalid',
      'https://a:b@example.invalid',
      'file:///test',
      'wss://host/v1?t=x',
      'https://host/#token',
    ]) {
      expect(() => deviceAddress(url), throwsFormatException);
    }
    expect(deviceAddress('wss://device.invalid').path, '/v1');
    expect(deviceAddress('http://[::1]:7816').host, '::1');
  });
  test('取消与撤销立即停止在途 WebSocket 请求', () async {
    final grant = await box.pairDevice(
      'ws://$address',
      secret,
      searchable: true,
    );
    final scope = RequestScope();
    final pending = box.fetch(box.enabled.single, wd: 'hang', scope: scope);
    final observed = expectLater(pending, throwsA(isA<RequestCancelled>()));
    await provider.waiting.future.timeout(const Duration(seconds: 2));
    scope.cancel();
    await observed.timeout(const Duration(seconds: 3));
    await box.unpairDevice(grant);
    await provider.cancelled.future.timeout(const Duration(seconds: 3));
    expect(box.cachedCount, 0);
  });
}
