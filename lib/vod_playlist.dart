part of 'core.dart';

typedef ByteWindow = ({int start, int length});

class MediaPart {
  final String url;
  final ByteWindow? window;
  final bool init;
  const MediaPart(this.url, {this.window, this.init = false});
}

class SavePlan {
  final ResolvedMedia source;
  final List<MediaPart> parts;
  final String extension;
  final bool hls;
  const SavePlan(this.source, this.parts, this.extension, {this.hls = false});
}

ByteWindow _byteRange(String raw, {int? next}) {
  final match = RegExp(r'^(\d+)(?:@(\d+))?$').firstMatch(raw.trim());
  final count = int.tryParse(match?[1] ?? '') ?? 0;
  final start = match?[2] == null ? next : int.tryParse(match![2]!);
  if (count <= 0 ||
      start == null ||
      start < 0 ||
      count > 0x100000000 ||
      start > 0x10000000000) {
    throw const FormatException('播放列表的字节范围无效');
  }
  return (start: start, length: count);
}

String _downloadUrl(String base, String value) {
  final url = absolute(base, value);
  if (url.isEmpty || Uri.parse(url).userInfo.isNotEmpty) {
    throw const FormatException('只支持不含账号的 HTTP(S) 媒体');
  }
  return url;
}

void _verifyManifest(String raw) {
  if (!raw.trimLeft().startsWith('#EXTM3U')) {
    throw const FormatException('无效的 HLS 列表');
  }
  for (final row in const LineSplitter().convert(raw)) {
    final line = row.trim();
    if (line.startsWith('#EXT-X-SESSION-KEY:') ||
        line.startsWith('#EXT-X-KEY:') &&
            str(_attributes(line)['method']).toUpperCase() != 'NONE') {
      throw const FormatException('不能保存加密或受保护的播放列表');
    }
    if (line.startsWith('#EXT-X-MEDIA:') &&
        _attributes(line)['type'] == 'AUDIO' &&
        _attributes(line)['uri'] != null) {
      throw const FormatException('暂不支持独立音频轨道的 HLS 保存');
    }
    if (line.startsWith('#EXT-X-I-FRAMES-ONLY') ||
        line.startsWith('#EXT-X-GAP') ||
        line.startsWith('#EXT-X-PART:') ||
        line == '#EXT-X-DISCONTINUITY') {
      throw const FormatException('暂不支持有缺口、时间轴不连续或低延迟的列表');
    }
  }
}

SavePlan vodPlaylist(ResolvedMedia source, String url, String raw) {
  _verifyManifest(raw);
  final rows = const LineSplitter().convert(raw).map((s) => s.trim());
  if (!rows.contains('#EXT-X-ENDLIST')) {
    throw const FormatException('请使用已结束的点播列表，无法保存直播');
  }
  final parts = <MediaPart>[];
  String range = '';
  bool duration = false, ended = false;
  for (final line in rows) {
    if (line.isEmpty) continue;
    if (line.startsWith('#EXT-X-MAP:')) {
      if (parts.isNotEmpty) throw const FormatException('暂不支持多个初始化片段');
      final attrs = _attributes(line);
      final span = str(attrs['byterange']);
      parts.add(
        MediaPart(
          _downloadUrl(url, str(attrs['uri'])),
          init: true,
          window: span.isEmpty ? null : _byteRange(span, next: 0),
        ),
      );
    } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
      range = line.substring(line.indexOf(':') + 1);
      if (range.isEmpty) throw const FormatException('未指定字节范围');
    } else if (line.startsWith('#EXTINF:')) {
      final seconds = double.tryParse(line.split(':')[1].split(',').first);
      if (seconds == null || !seconds.isFinite || seconds < 0 || duration) {
        throw const FormatException('分片时长无效');
      }
      duration = true;
    } else if (line == '#EXT-X-ENDLIST') {
      ended = true;
    } else if (!line.startsWith('#')) {
      if (!duration || ended) throw const FormatException('播放列表条目顺序不正确');
      final address = _downloadUrl(url, line);
      final prev = parts.lastOrNull;
      final window = prev?.url == address ? prev?.window : null;
      parts.add(
        MediaPart(
          address,
          window: range.isEmpty
              ? null
              : _byteRange(
                  range,
                  next: window == null ? null : window.start + window.length,
                ),
        ),
      );
      if (parts.length > 25000) throw const FormatException('分片过多');
      range = '';
      duration = false;
    }
  }
  if (parts.isEmpty || parts.last.init || duration || range.isNotEmpty) {
    throw const FormatException('未取得完整的点播分片');
  }
  return SavePlan(source, parts, parts.first.init ? 'mp4' : 'ts', hls: true);
}
