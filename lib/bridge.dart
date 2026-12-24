part of 'core.dart';

/// The marker is created in this isolate. JSON from an imported subscription
/// cannot create a valid marker or select a local program.
class _PairId {}

Uri deviceAddress(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !const {'http', 'https', 'ws', 'wss'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('请填写不含账号、参数或片段的 HTTP(S) / WS(S) 地址');
  }
  if (const {'http', 'ws'}.contains(uri.scheme) &&
      InternetAddress.tryParse(uri.host)?.isLoopback != true) {
    throw const FormatException('局域网服务请使用 HTTPS 或 WSS。明文连接仅允许本机回环 IP');
  }
  if (uri.port == 0 && uri.hasPort) throw const FormatException('端口无效');
  return uri.path.isEmpty || uri.path == '/' ? uri.replace(path: '/v1') : uri;
}

/// WebSocket.connect uses only openUrl. Disallow even same-origin redirects
/// before attaching a pairing secret or a session credential.
class _DirectClient implements HttpClient {
  final HttpClient client;
  _DirectClient(this.client);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<J> _deviceCall(
  Uri address,
  String token,
  String method,
  J args,
  RequestScope? parent,
  Duration timeout,
) async {
  if (!RegExp(r'^[A-Za-z0-9._~-]{12,256}$').hasMatch(token)) {
    throw const FormatException('请检查配对码');
  }
  final scope = RequestScope();
  parent?.listen(scope.cancel);
  final http = scope.client()..findProxy = (_) => 'DIRECT';
  final isSocket = {'ws', 'wss'}.contains(address.scheme);
  final trace = parent?.trace(isSocket ? 'WS' : 'POST');
  const max = 8000000;
  final body = jsonEncode({'version': 1, 'method': method, 'params': args});
  final auth = 'Bearer $token';
  WebSocket? socket;
  void abort() {
    unawaited(socket?.close());
  }

  scope.listen(abort);

  Future<J> request() async {
    if (utf8.encode(body).length > 65536) throw const FormatException('设备请求过大');
    final String raw;
    if (isSocket) {
      final opened = await WebSocket.connect(
        address.toString(),
        headers: {'Authorization': auth},
        compression: CompressionOptions.compressionOff,
        customClient: _DirectClient(http),
      );
      socket = opened;
      if (scope.cancelled) {
        unawaited(opened.close());
        scope.check();
      }
      opened.add(body);
      final input = await opened.first;
      if (input is! String || input.length > max) {
        throw const FormatException('设备响应过大或无效');
      }
      raw = input;
      trace?.status = 101;
      trace?.type = 'JSON';
      trace?.bytes = utf8.encode(raw).length;
    } else {
      final req = await http.postUrl(address);
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.headers.set('Authorization', auth);
      req.add(utf8.encode(body));
      final response = await req.close();
      trace?.receive(response);
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final out = BytesBuilder(copy: false);
      await for (final bytes in response) {
        scope.check();
        out.add(bytes);
        trace?.bytes = out.length;
        if (out.length > max) throw const FormatException('设备响应过大');
      }
      raw = utf8.decode(out.takeBytes());
    }
    scope.check();
    final decoded = jsonDecode(raw);
    if (decoded is! J || decoded['version'] != 1) {
      throw const FormatException('服务协议不兼容');
    }
    if (decoded['ok'] != true) {
      throw FormatException(switch (str(decoded['error'])) {
        'auth' => '配对已失效，请重新连接',
        'timeout' => '扩展处理超时',
        'busy' => '设备正忙，请稍后重试',
        'changed' => '本地文件已更改，请在服务端确认后重新配对',
        'unsupported' => '服务不支持该请求',
        _ => '设备处理请求失败，请检查服务端状态',
      });
    }
    final result = decoded['result'];
    if (result is! J) throw const FormatException('设备响应格式错误');
    return result;
  }

  try {
    return await request().timeout(timeout);
  } on WebSocketException {
    parent?.check();
    throw const FormatException('WebSocket 连接失败，请检查地址和配对码');
  } catch (_) {
    parent?.check();
    rethrow;
  } finally {
    parent?.unlisten(scope.cancel);
    scope.cancel();
  }
}

String _signature(J item) =>
    sha256.convert(utf8.encode(jsonEncode(item))).toString();

class DeviceGrant {
  final Uri address;
  final String siteId, name, engine, _token, _expected;
  final Set<String> actions;
  final bool addHome, searchable;
  final Duration timeout;
  final _PairId _binding = _PairId();
  final _work = RequestScope();
  String revision;
  bool get standalone => _expected.isEmpty;
  bool get active => !_work.cancelled;
  DeviceGrant._(
    this.address,
    this.siteId,
    this.name,
    this.engine,
    this._token,
    this._expected,
    this.actions,
    this.addHome,
    this.searchable,
    this.timeout,
    this.revision,
  );

  bool _matches(J s) =>
      !standalone && s['uid'] == siteId && _signature(s) == _expected;
  J _site(J? base) => {
    'uid': siteId,
    'key': base?['key'] ?? siteId,
    'source': base?['source'] ?? 'device',
    'name': base?['name'] ?? name,
    'group': base?['group'] ?? '配对设备',
    'searchable':
        searchable && actions.contains('search') && !off(base?['searchable'])
        ? 1
        : 0,
    'home': addHome,
    'manual': false,
    '_paired': _binding,
  };

  Future<J> invoke(String method, J args, [RequestScope? parent]) async {
    if (!actions.contains(method)) throw const FormatException('设备未提供此操作');
    _work.check();
    parent?.check();
    final task = RequestScope(diagnostic: parent?.diagnostic == true);
    parent?.listen(task.cancel);
    _work.listen(task.cancel);
    try {
      final result = await _deviceCall(
        address,
        _token,
        method,
        args,
        task,
        timeout,
      );
      task.check();
      return result;
    } finally {
      if (parent?.diagnostic == true) parent?.traces.addAll(task.traces);
      _work.unlisten(task.cancel);
      parent?.unlisten(task.cancel);
      task.cancel();
    }
  }

  Future<void> _revoke() async {
    if (!active) return;
    _work.cancel();
    try {
      await _deviceCall(
        address,
        _token,
        'revoke',
        {},
        null,
        const Duration(seconds: 3),
      );
    } catch (_) {
      // Revocation on this client is immediate, including when the server is offline.
    }
  }
}

extension Devices on Box {
  List<DeviceGrant> get devices => _grants.values.toList(growable: false);

  List<J> get connectedSites {
    final sites = unpairedSites;
    if (_grants.isEmpty) return sites;
    return [
      for (final s in sites)
        if (_grants[s['uid']]?._matches(s) == true)
          _grants[s['uid']]!._site(s)
        else
          s,
      for (final grant in _grants.values)
        if (grant.standalone && grant.active) grant._site(null),
    ];
  }

  void _expireGrants() {
    if (_grants.isEmpty) return;
    final available = {for (final s in unpairedSites) s['uid']: s};
    for (final grant in devices) {
      final s = available[grant.siteId];
      if (!grant.standalone && (s == null || !grant._matches(s))) {
        _grants.remove(grant.siteId);
        unawaited(grant._revoke());
      }
    }
  }

  DeviceGrant grantFor(J site) {
    final grant = _grants[site['uid']];
    if (grant == null ||
        !identical(site['_paired'], grant._binding) ||
        !grant.active ||
        (data['disabled'] is List &&
            (data['disabled'] as List).contains(grant.siteId))) {
      throw const FormatException('授权已撤销或站点已停用，请检查配对');
    }
    return grant;
  }

  Future<DeviceGrant> pairDevice(
    String url,
    String code, {
    J? bind,
    RequestScope? scope,
    bool addHome = false,
    bool searchable = false,
  }) async {
    final uri = deviceAddress(url);
    if (bind != null &&
        !{SiteKind.script, SiteKind.rules}.contains(classify(bind))) {
      throw const FormatException('只能绑定脚本或规则站点');
    }
    final duration = Duration(seconds: number(data['timeout'], 15));
    final info = await _deviceCall(
      uri,
      code.trim(),
      'pair',
      {},
      scope,
      duration,
    );
    scope?.check();
    final token = str(info['session']);
    final name = str(info['name']);
    final id = str(info['id']);
    final actions = info['actions'] is List
        ? (info['actions'] as List).whereType<String>().toSet()
        : <String>{};
    if (id.isEmpty ||
        id.length > 120 ||
        name.isEmpty ||
        name.length > 100 ||
        !RegExp(r'^[A-Za-z0-9._~-]{16,256}$').hasMatch(token) ||
        !actions.containsAll(['detail', 'play']) ||
        !actions.any({'home', 'search'}.contains)) {
      throw const FormatException('服务信息不完整或接口不兼容');
    }
    final siteId = bind == null
        ? 'device:${_signature({'endpoint': uri.toString(), 'id': id})}'
        : str(bind['uid']);
    final g = DeviceGrant._(
      uri,
      siteId,
      name,
      str(info['engine']),
      token,
      bind == null ? '' : _signature(bind),
      actions,
      addHome,
      searchable,
      duration,
      str(info['revision']),
    );
    if (_grants.containsKey(siteId) ||
        bind != null && !unpairedSites.any(g._matches)) {
      await g._revoke();
      throw const FormatException('已有配对或站点已变更，请先断开并重新选择');
    }
    _grants[siteId] = g;
    invalidate();
    return g;
  }

  Future<void> unpairDevice(DeviceGrant grant) async {
    if (_grants[grant.siteId] != grant) return;
    _grants.remove(grant.siteId);
    final future = grant._revoke();
    invalidate();
    await future;
  }

  Future<void> reloadDevice(DeviceGrant grant, RequestScope scope) async {
    final response = await grant.invoke('reload', {}, scope);
    grant.revision = str(response['revision']);
    invalidate();
  }

  Future<FeedResult> _deviceFeed(
    J site,
    FeedRequest req,
    RequestScope? scope,
  ) async {
    final g = grantFor(site);
    final reply = await g.invoke(req.action, {
      'page': req.pg,
      'categories': req.categories,
      if (req.ids.isNotEmpty) 'id': req.ids,
      if (req.t.isNotEmpty) 'id': req.t,
      if (req.wd.isNotEmpty) 'keyword': req.wd,
    }, scope);
    final data = reply['data'] is J ? reply['data'] as J : reply;
    if (data['list'] is! List && data['class'] is! List) {
      throw const FormatException('设备没有返回有效列表');
    }
    return (base: '', length: jsonEncode(data).length, data: data);
  }
}
