part of 'core.dart';

enum BulletStyle { scroll, top, bottom }

class Bullet {
  final int time, color;
  final BulletStyle style;
  final String text;
  const Bullet(this.time, this.text, this.color, this.style);
}

int _color(dynamic value) {
  final text = str(value);
  final rgb = text.startsWith('#')
      ? int.tryParse(text.substring(1), radix: 16)
      : int.tryParse(text);
  return rgb == null ? 0xffffff : rgb & 0xffffff;
}

int? _time(dynamic value) {
  final parts = str(value).split(':');
  if (parts.length > 3 || parts.isEmpty) return null;
  var seconds = 0.0;
  for (final p in parts) {
    final n = double.tryParse(p.replaceAll(',', '.'));
    if (n == null || !n.isFinite || n < 0) return null;
    seconds = seconds * 60 + n;
  }
  return seconds > 864000 ? null : (seconds * 1000).round();
}

List<Bullet> parseBullets(String input) {
  final raw = input.trimLeft();
  if (raw.length > 12000000) throw const FormatException('弹幕文件过大');
  final unique = <Bullet>[], seen = <(int, String)>{};
  void add(int? ms, dynamic text, dynamic mode, dynamic color) {
    if (ms == null || ms < 0 || ms > 864000000 || unique.length >= 80000) {
      return;
    }
    final label = str(text).replaceAll(RegExp(r'[\x00-\x1f]'), ' ');
    if (label.isEmpty || label.length > 160 || !seen.add((ms, label))) return;
    final style = switch (str(mode).toLowerCase()) {
      '5' || 'top' => BulletStyle.top,
      '4' || 'bottom' => BulletStyle.bottom,
      _ => BulletStyle.scroll,
    };
    unique.add(Bullet(ms, label, _color(color), style));
  }

  if (raw.startsWith('<')) {
    if (raw.contains('<!DOCTYPE')) throw const FormatException('不支持带文档类型声明的弹幕');
    final doc = XmlDocument.parse(raw);
    for (final node in doc.findAllElements('d')) {
      final p = str(node.getAttribute('p')).split(',');
      if (p.length >= 4) add(_time(p[0]), node.innerText, p[1], p[3]);
    }
  } else if (raw.startsWith('{') ||
      raw.startsWith('[') &&
          !raw.startsWith('[Script') &&
          !raw.startsWith('[Events]')) {
    final decoded = jsonDecode(raw);
    dynamic arr = decoded is J
        ? decoded['comments'] ??
              decoded['danmaku'] ??
              decoded['list'] ??
              decoded['data']
        : decoded;
    if (arr is J) arr = arr['comments'] ?? arr['list'];
    if (arr is List) {
      for (final e in arr) {
        if (e is List && e.length >= 4) {
          add(_time(e[0]), e[3], e[1], e[2]);
          continue;
        }
        if (e is! J) continue;
        final p = str(e['p']).split(',');
        final at =
            int.tryParse(str(e['progress'])) ??
            _time(e['time'] ?? e['t'] ?? e['start'] ?? p[0]);
        add(
          at,
          e['m'] ?? e['text'] ?? e['content'] ?? e['message'],
          e['mode'] ?? e['type'] ?? p.elementAtOrNull(1),
          e['color'] ??
              p.elementAtOrNull(e.containsKey('m') ? 2 : 3) ??
              p.elementAtOrNull(2),
        );
      }
    }
  } else {
    final tag = RegExp(r'\{[^}]*\}');
    final assColor = RegExp(r'\\(?:1)?c&H([0-9a-f]{6})&', caseSensitive: false);
    for (final row in const LineSplitter().convert(raw)) {
      if (!row.trimLeft().startsWith('Dialogue:')) continue;
      final fields = row.substring(row.indexOf(':') + 1).split(',');
      if (fields.length < 10) continue;
      final text = fields.skip(9).join(',');
      final color = assColor.firstMatch(text)?[1];
      final rgb = color == null
          ? null
          : '#${color.substring(4)}${color.substring(2, 4)}${color.substring(0, 2)}';
      add(
        _time(fields[1]),
        text.replaceAll(tag, '').replaceAll(r'\N', ' '),
        text.contains(r'\an8')
            ? 'top'
            : text.contains(r'\an2')
            ? 'bottom'
            : 'scroll',
        rgb,
      );
    }
  }
  if (unique.isEmpty) throw const FormatException('未识别到带时间的弹幕');
  unique.sort((a, b) => a.time.compareTo(b.time));
  return unique;
}

String matchEndpoint(String template, J? video, String episode) {
  final replacements = {
    'title': video == null ? '' : title(video),
    'episode': episode,
    'number': episodeKey(episode),
    'year': str(video?['vod_year']),
    'season': str(video?['vod_season']),
  };
  var url = template.trim();
  for (final e in replacements.entries) {
    url = url.replaceAll('{${e.key}}', Uri.encodeComponent(e.value));
  }
  if (!web(url)) throw const FormatException('请输入 HTTP(S) 地址');
  return url;
}

typedef FileChoice = ({String label, String url});

Future<List<FileChoice>> matchChoices(String raw, String base) async {
  if (raw.length < 64000) return matchingFiles(raw, base);
  return Isolate.run(() => matchingFiles(raw, base));
}

List<FileChoice> matchingFiles(String raw, String base) {
  if (!RegExp(r'^\s*(?:\{|\[\s*\{)').hasMatch(raw)) return [];
  final obj = jsonDecode(raw);
  dynamic list = obj;
  for (int depth = 0; depth < 3 && list is J; depth++) {
    final nested = list['list'] ?? list['data'] ?? list['results'];
    if (nested is List || nested is J) {
      list = nested;
    } else {
      list = [list];
    }
  }
  final out = <FileChoice>[];
  for (final item in maps(list)) {
    final path = absolute(
      base,
      item['url'] ?? item['download'] ?? item['file'],
    );
    if (path.isEmpty) continue;
    final name = str(item['name'] ?? item['title'] ?? item['language']);
    out.add((label: name.isEmpty ? '结果 ${out.length + 1}' : name, url: path));
    if (out.length == 80) break;
  }
  return out;
}

class BulletPreferences {
  final double size, opacity, region, seconds;
  final String palette;
  final List<String> words;
  final int delay;
  const BulletPreferences({
    required this.size,
    required this.opacity,
    required this.region,
    required this.seconds,
    required this.palette,
    required this.words,
    required this.delay,
  });
  factory BulletPreferences.read(J settings) {
    double read(String k, double d, double min, double max) {
      final v = double.tryParse(str(settings[k]));
      return v == null || !v.isFinite ? d : v.clamp(min, max);
    }

    final list = str(settings['words'])
        .toLowerCase()
        .split(RegExp('[,，;；\\n]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(100)
        .toList();
    return BulletPreferences(
      size: read('size', 23, 14, 48),
      opacity: read('opacity', .9, .15, 1),
      region: read('region', .5, .25, 1),
      seconds: read('seconds', 8, 4, 16),
      palette: str(settings['palette'] ?? '原色'),
      words: list,
      delay: number(settings['delay'], 0, min: -120000, max: 120000),
    );
  }
  bool allows(Bullet b) =>
      words.isEmpty || !words.any(b.text.toLowerCase().contains);
}
