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
    _clients.remove(client);
    client.close(force: true);
  }

  void listen(void Function() f) {
    check();
    _onCancel.add(f);
  }

  void unlisten(void Function() f) => _onCancel.remove(f);
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final c in _clients) {
      c.close(force: true);
    }
    _clients.clear();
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

/// Only a bounded sample is read. An HLS manifest alone is never evidence of
/// media data. Decode readiness is measured separately by the player.
extension StreamChecks on Box {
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
        final uri = Uri.parse(url);
        final req = await client.getUrl(uri);
        final same = uri.origin == Uri.parse(media.url).origin;
        final h = {...headers(url), if (same) ...media.headers};
        h.forEach(req.headers.set);
        final trace = scope?.trace('GET');
        final response = await req.close();
        trace?.receive(response);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        final base = response.redirects
            .fold(uri, (u, r) => u.resolveUri(r.location))
            .toString();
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
