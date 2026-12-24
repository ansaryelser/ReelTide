part of 'core.dart';

/// Each operation owns its clients. Cancelling a search must never close a
/// socket being used by another screen, or cache a late response.
class RequestScope {
  final bool diagnostic;
  final traces = <RequestTrace>[];
  RequestScope({this.diagnostic = false});

  RequestTrace? trace(String method) {
    if (!diagnostic || _cancelled || traces.length >= 16) return null;
    final trace = RequestTrace(method);
    traces.add(trace);
    return trace;
  }

  final _clients = <HttpClient>{};
  final _onCancel = <void Function()>{};
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void check() {
    if (_cancelled) throw const RequestCancelled();
  }

  HttpClient client() {
    check();
    final client = HttpClient();
    _clients.add(client);
    return client;
  }

  void release(HttpClient client) {
    if (_clients.remove(client)) client.close(force: true);
  }

  void listen(void Function() f) {
    check();
    _onCancel.add(f);
  }

  void unlisten(void Function() f) => _onCancel.remove(f);
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    // close(force: true) may synchronously unwind a pending request and
    // call release() again. Detach the whole batch before closing any socket.
    final pending = _clients.toList(growable: false);
    _clients.clear();
    for (final c in pending) {
      c.close(force: true);
    }
    for (final f in _onCancel.toList()) {
      f();
    }
    _onCancel.clear();
  }
}

class RequestCancelled implements Exception {
  const RequestCancelled();
  @override
  String toString() => '操作已取消';
}

typedef MediaProbe = ({int elapsed, int bytes, int playlists, String type});

/// A source can authenticate requests to its own origin. A link or redirect
/// to a different port, scheme or host must not inherit those credentials.
Map<String, String> scopedHeaders(
  String base,
  String target,
  Map<String, String> input,
) {
  if (input.isEmpty) return const {};
  if (web(base) &&
      web(target) &&
      Uri.parse(base).origin == Uri.parse(target).origin) {
    return input;
  }
  return {
    for (final e in input.entries)
      if (e.key.toLowerCase() == 'user-agent') e.key: e.value,
  };
}

typedef _Response = ({
  Uri uri,
  HttpClientResponse response,
  RequestTrace? trace,
});

extension _HttpReads on Box {
  Future<_Response> _open(
    HttpClient http,
    String address, {
    Map<String, String>? extra,
    J? post,
    String? token,
    RequestScope? scope,
    bool redirects = true,
  }) async {
    if (!web(address)) throw const FormatException('仅支持 HTTP(S) 地址');
    var uri = Uri.parse(address);
    final method = post == null ? 'GET' : 'POST';
    final seen = <Uri>{};
    var custom = {...headers(address), ...?extra};
    while (true) {
      scope?.check();
      if (seen.length >= 6 || !seen.add(uri)) {
        throw const FormatException('重定向次数过多或形成循环');
      }
      final req = await http.openUrl(method, uri);
      req.followRedirects = false;
      custom.forEach(req.headers.set);
      if (post != null) {
        req.headers.contentType = ContentType.json;
        if (token != null && token.isNotEmpty) {
          req.headers.set('Authorization', 'Bearer $token');
        }
        req.add(utf8.encode(jsonEncode(post)));
      }
      final trace = scope?.trace(method);
      final res = await req.close();
      trace?.receive(res);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return (uri: uri, response: res, trace: trace);
      }
      await res.listen((_) {}, onError: (_) {}).cancel();
      // Never replay JSON bodies or bearer tokens on a redirected POST.
      if (post != null ||
          !redirects ||
          !const {301, 302, 303, 307, 308}.contains(res.statusCode)) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final next = absolute(
        uri.toString(),
        res.headers.value(HttpHeaders.locationHeader),
      );
      if (next.isEmpty) throw const FormatException('重定向地址无效');
      final target = Uri.parse(next);
      if (target.userInfo.isNotEmpty ||
          uri.scheme == 'https' && target.scheme != 'https') {
        throw const FormatException('拒绝不安全的重定向');
      }
      custom = scopedHeaders(uri.toString(), next, custom);
      uri = target;
    }
  }
}

/// Only a bounded sample is read. An HLS manifest alone is never evidence of
/// media data. Decode readiness is measured separately by the player.
extension StreamChecks on Box {
  Future<Uint8List> artwork(String url, Map<String, String> headers) async {
    final client = HttpClient();
    Future<Uint8List> read() async {
      final opened = await _open(client, url, extra: headers);
      const limit = 12 * 1024 * 1024;
      final bytes = BytesBuilder(copy: false);
      final res = opened.response;
      if (res.contentLength > limit) throw const FormatException('图片过大');
      await for (final chunk in res) {
        if (bytes.length + chunk.length > limit) {
          throw const FormatException('图片过大');
        }
        bytes.add(chunk);
      }
      if (bytes.isEmpty) throw const FormatException('图片内容为空');
      return bytes.takeBytes();
    }

    try {
      return await read().timeout(
        Duration(seconds: number(data['timeout'], 15)),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<MediaProbe> probeMedia(
    ResolvedMedia media, {
    RequestScope? scope,
    Duration limit = const Duration(seconds: 8),
  }) async {
    final local = RequestScope();
    scope?.listen(local.cancel);
    final clock = Stopwatch()..start();
    final visited = <String>{};
    Future<MediaProbe> inspect(String url, int depth) async {
      if (depth > 3 || !web(url) || !visited.add(url)) {
        throw const FormatException('播放列表嵌套异常');
      }
      final client = local.client();
      try {
        final opened = await _open(
          client,
          url,
          extra: scopedHeaders(media.url, url, media.headers),
          scope: scope,
        );
        final base = opened.uri.toString(),
            response = opened.response,
            trace = opened.trace;
        final mime = response.headers.contentType?.mimeType ?? '';
        if (mime == 'text/html' || mime.contains('json')) {
          throw const FormatException('返回页面或错误信息');
        }
        final buffer = BytesBuilder();
        bool? playlist;
        await for (final chunk in response) {
          local.check();
          buffer.add(chunk);
          trace?.bytes = buffer.length;
          if (buffer.length < 32) continue;
          playlist ??= utf8
              .decode(buffer.toBytes().take(32).toList(), allowMalformed: true)
              .trimLeft()
              .startsWith('#EXTM3U');
          if (!playlist) break;
          if (buffer.length > 1048576) throw const FormatException('播放列表过大');
        }
        final bytes = buffer.takeBytes();
        final head = utf8
            .decode(bytes.take(150).toList(), allowMalformed: true)
            .trimLeft()
            .toLowerCase();
        if (head.startsWith('#extm3u')) {
          final text = utf8.decode(bytes, allowMalformed: true);
          final next = const LineSplitter()
              .convert(text)
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty && !s.startsWith('#'))
              .firstOrNull;
          if (next == null) throw const FormatException('播放列表没有分片');
          return inspect(absolute(base, next), depth + 1);
        }
        if (bytes.length < 16 ||
            head.startsWith('<html') ||
            head.startsWith('<!doctype') ||
            head.startsWith('{') ||
            head.startsWith('[') ||
            head.startsWith('#ext') ||
            mime == 'text/plain' && !head.contains('<mpd')) {
          throw const FormatException('未返回媒体数据');
        }
        return (
          elapsed: clock.elapsedMilliseconds,
          bytes: bytes.length,
          playlists: depth,
          type: depth > 0
              ? 'HLS'
              : mime.isEmpty
              ? '媒体'
              : mime,
        );
      } finally {
        local.release(client);
      }
    }

    try {
      return await inspect(media.url, 0).timeout(limit);
    } catch (_) {
      scope?.check();
      rethrow;
    } finally {
      scope?.unlisten(local.cancel);
      local.cancel();
    }
  }
}
