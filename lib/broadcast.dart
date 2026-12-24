part of 'core.dart';

Map<String, String> requestHeaders(dynamic h) {
  if (h is! Map) return {};
  final out = <String, String>{};
  for (final pair in h.entries) {
    final key = str(pair.key).toLowerCase(), value = str(pair.value);
    if (!RegExp(r'^[a-z0-9-]{1,64}$').hasMatch(key) ||
        const {
          'host',
          'content-length',
          'connection',
          'transfer-encoding',
          'upgrade',
          'proxy-authorization',
        }.contains(key)) {
      continue;
    }
    if (value.isEmpty ||
        value.length > 8192 ||
        value.codeUnits.any((c) => c < 32 || c > 255)) {
      continue;
    }
    out[key == 'user-agent'
            ? 'User-Agent'
            : key == 'referer'
            ? 'Referer'
            : key] =
        value;
  }
  return out;
}

class Broadcast {
  final String name, group;
  final urls = <String>[];
  final headers = <String, Map<String, String>>{};
  String id = '', logo = '', replay = '', listName = '';
  int days = 7;
  Broadcast(this.group, this.name);
  String get key => jsonEncode([group, name]);
  String get lookup => listName.isEmpty ? name : listName;
  void merge(Broadcast other) {
    if (id.isEmpty) id = other.id;
    if (logo.isEmpty) logo = other.logo;
    if (listName.isEmpty) listName = other.listName;
    if (replay.isEmpty) {
      replay = other.replay;
      days = other.days;
    }
    for (final url in other.urls) {
      if (!headers.containsKey(url)) {
        urls.add(url);
        headers[url] = other.headers[url] ?? {};
      }
    }
  }

  List<Line> get lines => [
    for (final (i, u) in urls.indexed)
      (name: '线路 ${i + 1}', episodes: [(name: name, url: u)]),
  ];
  int preferred(Map<String, int> timings, Map<String, bool> health) {
    int score(String u) => health[u] == false ? 99999999 : timings[u] ?? 999999;
    var best = 0;
    for (var i = 1; i < urls.length; i++) {
      if (score(urls[i]) < score(urls[best])) best = i;
    }
    return best;
  }
}

class LiveDirectory {
  final stations = <String, Broadcast>{};
  final schedules = <String>{};
  final guide = ProgrammeGuide();
  Channels get groups {
    final result = <String, Map<String, List<String>>>{};
    for (final item in stations.values) {
      (result[item.group] ??= {})[item.name] = item.urls;
    }
    return result;
  }

  void add(Broadcast entry) {
    if (entry.name.isEmpty || entry.urls.isEmpty) return;
    final current = stations[entry.key];
    if (current == null) {
      stations[entry.key] = entry;
    } else {
      current.merge(entry);
    }
  }

  void merge(LiveDirectory other) {
    for (final item in other.stations.values) {
      add(item);
    }
    schedules.addAll(other.schedules);
  }
}

final _tagPattern = RegExp(
  r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^,\s]+))''',
  caseSensitive: false,
);
Map<String, String> _attributes(String s) => {
  for (final m in _tagPattern.allMatches(s))
    m[1]!.toLowerCase(): (m[2] ?? m[3] ?? m[4] ?? '').trim(),
};
String _link(String base, String input) {
  if (web(input)) return input;
  if (!web(base) || input.isEmpty) return '';
  return absolute(base, input);
}

void _addLink(
  Broadcast item,
  String raw,
  String base,
  Map<String, String> defaults,
) {
  for (final entry in raw.split(
    RegExp(r'#(?=https?://)', caseSensitive: false),
  )) {
    final parts = entry.split('|');
    final u =
        (parts.first.contains('?')
                ? parts.first
                : parts.first.split(r'$').first)
            .trim();
    if (u.isEmpty || (!web(u) && !web(base))) continue;
    final url = _link(base, u);
    if (!web(url) || item.headers.containsKey(url)) continue;
    final headers = {...defaults};
    if (parts.length > 1) {
      try {
        headers.addAll(requestHeaders(Uri.splitQueryString(parts[1])));
      } on FormatException {
        /* Skip invalid header overrides. */
      }
    }
    item.urls.add(url);
    item.headers[url] = headers;
  }
}

LiveDirectory readPlaylist(
  String raw, {
  String base = '',
  Map<String, String> defaults = const {},
}) {
  final output = LiveDirectory();
  String group = '其他', name = '';
  var properties = <String, String>{}, options = <String, String>{};
  final manifest =
      raw.contains('#EXT-X-TARGETDURATION') ||
      raw.contains('#EXT-X-STREAM-INF:');
  if (manifest && web(base)) {
    final item = Broadcast(group, '直播');
    _addLink(item, base, '', defaults);
    output.add(item);
    return output;
  }
  for (final row in const LineSplitter().convert(raw)) {
    final line = row.trim();
    if (line.isEmpty) continue;
    final upper = line.toUpperCase();
    if (upper.startsWith('#EXTM3U')) {
      final tags = _attributes(line);
      for (final address in str(
        tags['x-tvg-url'] ?? tags['url-tvg'] ?? tags['tvg-url'],
      ).split(',')) {
        final u = _link(base, address.trim());
        if (web(u)) output.schedules.add(u);
      }
      continue;
    }
    if (upper.startsWith('#EXTGRP:')) {
      group = line.substring(8).trim();
      continue;
    }
    if (upper.startsWith('#EXTINF')) {
      properties = _attributes(line);
      group = str(properties['group-title']);
      if (group.isEmpty) group = '其他';
      var quote = '', split = -1;
      for (var i = 0; i < line.length; i++) {
        final c = line[i];
        if (quote.isEmpty && (c == '"' || c == "'")) {
          quote = c;
        } else if (quote == c) {
          quote = '';
        } else if (quote.isEmpty && c == ',') {
          split = i;
          break;
        }
      }
      name = split < 0 ? '' : line.substring(split + 1).trim();
      if (name.isEmpty) name = str(properties['tvg-name']);
      options = {};
      continue;
    }
    if (upper.startsWith('#EXTVLCOPT:')) {
      final parts = line.substring(11).split('=');
      final key = parts.first.toLowerCase();
      const allowed = {
        'http-user-agent': 'User-Agent',
        'http-referrer': 'Referer',
        'http-referer': 'Referer',
        'http-origin': 'Origin',
      };
      if (allowed.containsKey(key)) {
        options[allowed[key]!] = parts.skip(1).join('=');
      }
      continue;
    }
    if (line.startsWith('#')) continue;
    var link = line;
    if (!web(line) && line.contains(',') && name.isEmpty) {
      name = line.split(',').first.trim();
      link = line.substring(line.indexOf(',') + 1).trim();
      if (link.toLowerCase().contains('#genre#')) {
        group = name;
        name = '';
        continue;
      }
    }
    if (name.isEmpty) continue;
    final item = Broadcast(group.isEmpty ? '其他' : group, name)
      ..id = str(properties['tvg-id'])
      ..listName = str(properties['tvg-name'])
      ..logo = _link(base, str(properties['tvg-logo']))
      ..days = number(properties['catchup-days'], 7, max: 90)
      ..replay = str(properties['catchup-source']);
    _addLink(item, link, base, {...defaults, ...requestHeaders(options)});
    if (properties['catchup'] == 'append' &&
        item.urls.isNotEmpty &&
        item.replay.isNotEmpty) {
      item.replay = item.urls.first + item.replay;
    }
    output.add(item);
    name = '';
    properties = {};
    options = {};
  }
  return output;
}

extension Broadcasts on Box {
  Future<LiveDirectory> broadcast(
    J source, {
    bool userFile = false,
    RequestScope? scope,
  }) async {
    final result = LiveDirectory();
    final defaults = <String, String>{
      ...requestHeaders(source['headers'] ?? source['header']),
      ...requestHeaders({
        'User-Agent': source['ua'],
        'Referer': source['referer'],
      }),
    };
    for (final channel in maps(source['channels'])) {
      final name = str(channel['name']);
      final group = str(channel['group'] ?? source['name']);
      final b = Broadcast(group.isEmpty ? '其他' : group, name)
        ..id = str(channel['tvg-id'] ?? channel['id'])
        ..logo = str(channel['logo'])
        ..replay = str(channel['catchup-source']);
      final links = channel['urls'] ?? channel['url'];
      for (final entry in links is List ? links : [links]) {
        _addLink(b, str(entry), '', {
          ...defaults,
          ...requestHeaders(channel['headers'] ?? channel['header']),
        });
      }
      result.add(b);
    }
    final address = str(source['url']);
    try {
      final String raw;
      if (userFile && str(source['file']).isNotEmpty) {
        final f = File(str(source['file']));
        if (!f.isAbsolute || await f.length() > 16000000) {
          throw const FormatException('直播文件路径无效或超过 16 MB');
        }
        raw = await f.readAsString();
      } else if (userFile && str(source['text']).isNotEmpty) {
        raw = str(source['text']);
      } else if (web(address)) {
        raw = await get(address, scope: scope, extra: defaults);
      } else {
        raw = '';
      }
      scope?.check();
      if (raw.isNotEmpty) {
        result.merge(readPlaylist(raw, base: address, defaults: defaults));
      }
    } catch (_) {
      scope?.check();
      if (result.stations.isEmpty) rethrow;
    }
    final epg = str(source['epg'] ?? source['epgUrl']);
    if (web(epg)) result.schedules.add(epg);
    if (result.stations.isEmpty) throw const FormatException('未找到可用频道');
    return result;
  }
}
