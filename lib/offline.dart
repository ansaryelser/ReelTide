part of 'core.dart';

typedef SaveProgress = ({
  int bytes,
  int completed,
  int parts,
  double? fraction,
});

String mediaFilename(String title, String extension) {
  var name = title
      .replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  name = String.fromCharCodes(
    name.runes.take(96),
  ).replaceAll(RegExp(r'[ .]+$'), '');
  if (name.isEmpty) name = '影片';
  if (RegExp(
    r'^(CON|PRN|AUX|NUL|COM\d|LPT\d)(?:\.|$)',
    caseSensitive: false,
  ).hasMatch(name)) {
    name = '_$name';
  }
  return '$name.$extension';
}

String shareText(J item, String episode, int seconds) {
  String plain(dynamic input) {
    final value = str(input);
    if (web(value) ||
        RegExp(
          r'https?://|[?&]\w+=|bearer\s+|(?:cookie|authorization|token|password|api[_-]?key)\s*[:=]|[a-z]:\\',
          caseSensitive: false,
        ).hasMatch(value)) {
      return '';
    }
    return String.fromCharCodes(
      value.replaceAll(RegExp(r'[\x00-\x1f]'), ' ').runes.take(120),
    );
  }

  final t = plain(item['vod_name']), ep = plain(episode);
  final year = str(item['vod_year']);
  final time = Duration(
    seconds: seconds.clamp(0, 864000),
  ).toString().split('.').first;
  return [
    if (t.isNotEmpty) '《$t》',
    if (RegExp(r'^\d{4}$').hasMatch(year)) year,
    if (ep.isNotEmpty) ep,
    if (seconds > 0) time,
  ].join('  ·  ');
}

const directExtensions = {
  'mp4',
  'm4v',
  'mkv',
  'mov',
  'avi',
  'webm',
  'flv',
  'ts',
  'm2ts',
  'wmv',
  'mpg',
  'mpeg',
  'rmvb',
  'mxf',
  'asf',
  'mp3',
  'aac',
  'm4a',
  'flac',
  'opus',
  'ogg',
  'wav',
};

String _extensionFor(Uri url, String mime) {
  final name = url.pathSegments.lastOrNull ?? '';
  final extension = name.contains('.')
      ? name.split('.').last.toLowerCase()
      : '';
  if (directExtensions.contains(extension)) return extension;
  return switch (mime) {
    'video/mp4' => 'mp4',
    'video/webm' => 'webm',
    'video/x-matroska' => 'mkv',
    'video/mp2t' => 'ts',
    'video/quicktime' => 'mov',
    'audio/mpeg' => 'mp3',
    'audio/mp4' => 'm4a',
    'audio/flac' => 'flac',
    'video/x-flv' => 'flv',
    _ => throw const FormatException('无法识别可保存的媒体封装'),
  };
}

void _checkHead(List<int> bytes, SavePlan plan, MediaPart part) {
  if (bytes.length < 16) throw const FormatException('媒体数据不完整');
  final prefix = ascii
      .decode(bytes.take(128).toList(), allowInvalid: true)
      .trimLeft()
      .toLowerCase();
  if (prefix.startsWith('<') ||
      prefix.startsWith('{') ||
      prefix.startsWith('[') ||
      prefix.startsWith('#ext') ||
      prefix.startsWith('mz')) {
    throw const FormatException('返回的是错误页面或非媒体文件');
  }
  if (!plan.hls) return;
  if (plan.extension == 'ts') {
    if (bytes.first != 0x47 || bytes.length > 188 && bytes[188] != 0x47) {
      throw const FormatException('分片不是标准 MPEG-TS');
    }
  } else {
    final type = ascii.decode(bytes.sublist(4, 8), allowInvalid: true);
    if (!(part.init
            ? const {'ftyp', 'moov'}
            : const {'styp', 'moof', 'sidx', 'emsg', 'prft'})
        .contains(type)) {
      throw const FormatException('不支持此分片格式');
    }
  }
}

class _DownloadClient {
  final Box box;
  final ResolvedMedia source;
  final RequestScope scope;
  final Duration idle;
  late final HttpClient http = scope.client()
    ..connectionTimeout = idle
    ..autoUncompress = false;
  _DownloadClient(this.box, this.source, this.scope, this.idle);

  Future<({Uri uri, HttpClientResponse response})> open(MediaPart part) async {
    var uri = Uri.parse(_downloadUrl(source.url, part.url));
    for (int n = 0; n < 5; n++) {
      scope.check();
      final req = await http.getUrl(uri).timeout(idle);
      req.followRedirects = false;
      final headers = {
        ...box.headers(uri.toString()),
        if (uri.origin == Uri.parse(source.url).origin) ...source.headers,
      };
      for (final h in headers.entries) {
        if (!const {
          'range',
          'accept-encoding',
          'host',
          'content-length',
          'connection',
          'transfer-encoding',
        }.contains(h.key.toLowerCase())) {
          req.headers.set(h.key, h.value);
        }
      }
      req.headers.set('Accept-Encoding', 'identity');
      final window = part.window;
      if (window != null) {
        req.headers.set(
          'Range',
          'bytes=${window.start}-${window.start + window.length - 1}',
        );
      }
      final res = await req.close().timeout(idle);
      if (res.isRedirect) {
        final next = _downloadUrl(
          uri.toString(),
          str(res.headers.value('location')),
        );
        await res.listen((_) {}, onError: (_) {}).cancel();
        if (uri.scheme == 'https' && Uri.parse(next).scheme != 'https') {
          throw const FormatException('拒绝降级到不安全的连接');
        }
        uri = Uri.parse(next);
        continue;
      }
      if (res.statusCode != (window == null ? 200 : 206)) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      if (window != null) {
        final content = str(res.headers.value('content-range'));
        if (!content.startsWith(
          'bytes ${window.start}-${window.start + window.length - 1}/',
        )) {
          throw const FormatException('服务器未按指定范围返回分片');
        }
      }
      final type = res.headers.contentType?.mimeType ?? '';
      final encoding = str(res.headers.value('content-encoding')).toLowerCase();
      if (type.contains('html') ||
          type.contains('json') ||
          type.contains('xml') ||
          type.contains('dash') ||
          (encoding.isNotEmpty && encoding != 'identity')) {
        throw const FormatException('不是可保存的媒体响应');
      }
      return (uri: uri, response: res);
    }
    throw const FormatException('跳转次数过多');
  }
}

extension OfflineMedia on Box {
  /// Resolve one VOD rendition. The first master variant follows the order
  /// advertised by the service. A manually selected rendition bypasses this.
  Future<SavePlan> prepareSave(
    ResolvedMedia media,
    RequestScope scope, {
    Duration idle = const Duration(seconds: 15),
  }) async {
    scope.check();
    final client = _DownloadClient(this, media, scope, idle);
    var url = media.url;
    try {
      final visited = <String>{};
      for (int i = 0; i < 4; i++) {
        if (!visited.add(url)) break;
        final (:response, :uri) = await client.open(MediaPart(url));
        final mime = response.headers.contentType?.mimeType ?? '';
        final raw = BytesBuilder(copy: false);
        bool? playlist;
        await for (final chunk in response.timeout(idle)) {
          scope.check();
          raw.add(chunk);
          if (raw.length < 128) continue;
          playlist ??= utf8
              .decode(raw.toBytes().take(32).toList(), allowMalformed: true)
              .trimLeft()
              .startsWith('#EXTM3U');
          if (!playlist) break;
          if (raw.length > 4000000) throw const FormatException('HLS 列表过大');
        }
        final data = raw.takeBytes();
        final prefix = utf8
            .decode(data.take(32).toList(), allowMalformed: true)
            .trimLeft();
        if (!prefix.startsWith('#EXTM3U')) {
          if (mime.contains('mpegurl') ||
              uri.path.toLowerCase().endsWith('.m3u8')) {
            throw const FormatException('没有收到有效的点播列表');
          }
          final plan = SavePlan(media, [
            MediaPart(url),
          ], _extensionFor(uri, mime));
          _checkHead(data, plan, plan.parts.single);
          return plan;
        }
        final text = utf8.decode(data);
        _verifyManifest(text);
        final options = hlsQualities(text, uri.toString(), media.headers);
        if (options.isEmpty) return vodPlaylist(media, uri.toString(), text);
        url = options.values.first.url;
      }
      throw const FormatException('播放列表嵌套异常');
    } catch (_) {
      scope.check();
      rethrow;
    } finally {
      if (!scope.cancelled) scope.release(client.http);
    }
  }

  Future<int> saveMedia(
    SavePlan plan,
    File target,
    RequestScope scope, {
    void Function(SaveProgress)? progress,
    Duration idle = const Duration(seconds: 15),
  }) async {
    scope.check();
    final name = target.uri.pathSegments.last;
    if (!target.isAbsolute ||
        !directExtensions.contains(plan.extension) ||
        !name.toLowerCase().endsWith('.${plan.extension}') ||
        name.contains(':') ||
        name.contains('\x00')) {
      throw FormatException('请选择 .${plan.extension} 文件');
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const FormatException('文件已存在，请另选名称');
    }
    final dir = await target.parent.createTemp('.reeltide-');
    final tmp = File('${dir.path}/media.part');
    final client = _DownloadClient(this, plan.source, scope, idle);
    int total = 0, completed = 0;
    RandomAccessFile? out;
    final tick = Stopwatch()..start();
    try {
      scope.check();
      out = await tmp.open(mode: FileMode.writeOnly);
      for (final part in plan.parts) {
        final (:response, uri: _) = await client.open(part);
        final expected = part.window?.length ?? response.contentLength;
        int received = 0;
        final probe = BytesBuilder(copy: false);
        bool checked = false;
        void validate() {
          _checkHead(probe.takeBytes(), plan, part);
          checked = true;
        }

        void report() {
          progress?.call((
            bytes: total,
            completed: completed,
            parts: plan.parts.length,
            fraction: completed == plan.parts.length
                ? 1.0
                : expected > 0
                ? ((completed + received / expected) / plan.parts.length).clamp(
                    0.0,
                    1.0,
                  )
                : plan.hls
                ? completed / plan.parts.length
                : null,
          ));
          tick.reset();
        }

        await for (final chunk in response.timeout(idle)) {
          scope.check();
          if (!checked) {
            probe.add(chunk);
            if (probe.length >= 376) validate();
          }
          received += chunk.length;
          total += chunk.length;
          if (expected >= 0 && received > expected) {
            throw const FormatException('媒体大小异常');
          }
          if (total > 1024 * 1024 * 1024 * 256) {
            throw const FormatException('单个任务超过 256 GB');
          }
          await out.writeFrom(chunk);
          if (tick.elapsedMilliseconds >= 180) report();
        }
        if (!checked) validate();
        if (expected >= 0 && received != expected ||
            plan.hls && plan.extension == 'ts' && received % 188 != 0) {
          throw const FormatException('媒体大小与期望不符，已取消保存');
        }
        completed++;
        if (completed == plan.parts.length) report();
      }
      await out.flush();
      await out.close();
      out = null;
      scope.check();
      if (completed == 0 || total == 0) throw const FormatException('没有可保存的内容');
      // Reserve the destination only after the entire transfer succeeds.
      // Never replace a pre-existing file, including one created mid-transfer.
      await target.create(exclusive: true);
      try {
        scope.check();
        await tmp.rename(target.path);
      } catch (_) {
        if (await target.exists() && await target.length() == 0) {
          await target.delete();
        }
        rethrow;
      }
      return total;
    } catch (_) {
      scope.check();
      rethrow;
    } finally {
      if (!scope.cancelled) scope.release(client.http);
      try {
        await out?.close();
      } on FileSystemException {
        /* already closed */
      }
      if (await tmp.exists()) await tmp.delete();
      await dir.delete();
    }
  }
}
