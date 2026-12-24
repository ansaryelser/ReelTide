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

/// Programme data stays with the list that advertised the endpoint. Two lists
/// can use the same station id, and even two aliases of a merged station can
/// require different names in their queries.
class GuideFeed {
  final String address;
  final Map<String, String> headers;
  final bool local;
  final guide = ProgrammeGuide();
  GuideFeed(this.address, this.headers, {this.local = false});
  bool get perStation => !local && _stationParameter.hasMatch(address);
  String url({String name = '', String id = '', DateTime? day}) => local
      ? address
      : address.replaceAllMapped(
          _guideParameter,
          (m) => switch (m[1]) {
            'date' => (day ?? DateTime.now()).toIso8601String().substring(
              0,
              10,
            ),
            'id' => Uri.encodeComponent(id.isEmpty ? name : id),
            _ => Uri.encodeComponent(name),
          },
        );
}

final _stationParameter = RegExp(r'\{(?:name|channel|id)\}');
final _guideParameter = RegExp(r'\$?\{(name|channel|id|date)\}');

class StationGuide {
  final GuideFeed feed;
  final String name, id;
  DateTime? loaded;
  StationGuide(this.feed, this.name, this.id);
  String url([DateTime? day]) => feed.url(name: name, id: id, day: day);
  bool needsLoad(DateTime now) =>
      feed.perStation &&
      (loaded == null ||
          now.difference(loaded!).inMinutes >= 15 ||
          loaded!.day != now.day);
  List<Programme> get programmes => feed.guide.forStation(name, id: id);
}

class Broadcast {
  final String name, group;
  final urls = <String>[];
  final headers = <String, Map<String, String>>{};
  final listings = <StationGuide>[];
  String id = '', logo = '', replay = '', listName = '';
  Map<String, String> _logoHeaders = const {}, _replayHeaders = const {};
  int days = 7;
  Broadcast(this.group, this.name);
  String? _terms;
  void _prepare() {
    if (_terms != null) return;
    final label = _term(name);
    if (!_han.hasMatch(label)) {
      _terms = label;
      return;
    }
    final keys = TitleIndex._spell(name);
    _terms = '$label\n${keys.full}\n${keys.short}';
  }

  static final _han = RegExp(r'[\u3400-\u9fff]');
  late final String key = jsonEncode([group, name]);
  String get lookup => listName.isEmpty ? name : listName;

  int _version = -1;
  List<Programme> _combined = const [];
  List<Programme> get programmes {
    if (listings.isEmpty) return const [];
    if (listings.length == 1) return listings.first.programmes;
    final revision = listings.fold(0, (n, l) => n + l.feed.guide.revision);
    if (_version != revision) {
      _version = revision;
      final times = <DateTime>{};
      _combined = [
        for (final listing in listings)
          for (final p in listing.programmes)
            if (times.add(p.start)) p,
      ]..sort((a, b) => a.start.compareTo(b.start));
    }
    return _combined;
  }

  ({Programme? now, Programme? next}) upcoming([DateTime? time]) =>
      ProgrammeGuide.airing(programmes, time: time);

  Map<String, String> headersFor(String url) {
    if (url == logo) return _logoHeaders;
    if (headers.containsKey(url)) return headers[url]!;
    return scopedHeaders(replay, url, _replayHeaders);
  }

  void _assets(
    String base,
    Map<String, String> defaults, {
    bool append = false,
  }) {
    if (urls.isEmpty) return;
    final stream = urls.first;
    final context = web(base) ? base : stream;
    logo = _link(context, logo);
    if (replay.isNotEmpty) {
      // Append templates use the live URL, including any existing query.
      if (append && (replay.startsWith('?') || replay.startsWith('&'))) {
        replay =
            stream + (stream.contains('?') ? '&' : '?') + replay.substring(1);
      } else {
        replay = _link(context, replay);
      }
    }
    Map<String, String> asset(String target) => target.isEmpty
        ? const {}
        : {
            ...scopedHeaders(context, target, defaults),
            ...scopedHeaders(stream, target, headers[stream] ?? const {}),
          };
    _logoHeaders = asset(logo);
    _replayHeaders = asset(replay);
  }

  void merge(Broadcast other) {
    if (id.isEmpty) id = other.id;
    if (logo.isEmpty) {
      logo = other.logo;
      _logoHeaders = other._logoHeaders;
    }
    if (listName.isEmpty) listName = other.listName;
    if (replay.isEmpty) {
      replay = other.replay;
      _replayHeaders = other._replayHeaders;
      days = other.days;
    }
    if (other.listings.isNotEmpty) {
      listings.addAll(other.listings);
      _version = -1;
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
  final feeds = <GuideFeed>[];
  final byGroup = <String, List<Broadcast>>{};
  void _index() {
    for (final channel in stations.values) {
      channel._prepare();
    }
  }

  Iterable<Broadcast> search(String input) {
    final value = _term(input);
    if (value.isEmpty) return stations.values;
    return stations.values.where((s) {
      s._prepare();
      return s._terms!.contains(value);
    });
  }

  Set<String> get schedules => feeds.map((feed) => feed.address).toSet();
  bool get hasGuide => feeds.any((f) => !f.guide.empty);
  void attach(
    String address,
    Map<String, String> headers, {
    bool local = false,
  }) {
    if ((!local && !web(address)) || schedules.contains(address)) return;
    final feed = GuideFeed(address, headers, local: local);
    feeds.add(feed);
    for (final item in stations.values) {
      item.listings.add(StationGuide(feed, item.lookup, item.id));
    }
  }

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
      (byGroup[entry.group] ??= []).add(entry);
    } else {
      current.merge(entry);
    }
  }

  void merge(LiveDirectory other) {
    for (final item in other.stations.values) {
      add(item);
    }
    feeds.addAll(other.feeds);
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
  if (input.isEmpty) return '';
  if (web(input)) return input;
  if (!web(base)) return '';
  final url = absolute(base, input);
  return input.contains('{')
      ? url.replaceAll('%7B', '{').replaceAll('%7D', '}')
      : url;
}

void _addLink(
  Broadcast item,
  String raw,
  String base,
  Map<String, String> defaults, {
  Map<String, String> overrides = const {},
}) {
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
    final headers = {
      ...(base.isEmpty ? defaults : scopedHeaders(base, url, defaults)),
      ...overrides,
    };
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
  final guides = <String>{};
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
        if (web(u) && guides.length < 16) guides.add(u);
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
        'http-cookie': 'Cookie',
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
      ..logo = str(properties['tvg-logo'])
      ..days = number(properties['catchup-days'], 7, max: 90)
      ..replay = str(properties['catchup-source']);
    _addLink(item, link, base, defaults, overrides: requestHeaders(options));
    item._assets(
      base,
      defaults,
      append: properties['catchup']?.toLowerCase() == 'append',
    );
    output.add(item);
    name = '';
    properties = {};
    options = {};
  }
  for (final guide in guides) {
    output.attach(guide, scopedHeaders(base, guide, defaults));
  }
  return output;
}

// A separate top-level function keeps the platform client and cancel scope
// out of the isolate closure. Large lists do not block the window thread.
Future<LiveDirectory> _parsePlaylist(
  String raw,
  String base,
  Map<String, String> defaults,
) async {
  LiveDirectory read() => readPlaylist(raw, base: base, defaults: defaults);
  if (raw.length < 65536) return read();
  return Isolate.run(() => read().._index());
}

Future<LiveDirectory> _inlineChannels(
  List<J> channels,
  String address,
  Map<String, String> defaults,
  String listName,
) async {
  LiveDirectory read() {
    final result = LiveDirectory();
    for (final channel in channels) {
      final name = str(channel['name']);
      final group = str(channel['group'] ?? listName);
      final b = Broadcast(group.isEmpty ? '其他' : group, name)
        ..id = str(channel['tvg-id'] ?? channel['id'])
        ..listName = str(channel['tvg-name'])
        ..days = number(channel['catchup-days'], 7, max: 90)
        ..logo = str(channel['logo'] ?? channel['tvg-logo'])
        ..replay = str(channel['catchup-source']);
      final links = channel['urls'] ?? channel['url'];
      for (final entry in links is List ? links : [links]) {
        _addLink(
          b,
          str(entry),
          address,
          defaults,
          overrides: requestHeaders(channel['headers'] ?? channel['header']),
        );
      }
      b._assets(address, defaults, append: channel['catchup'] == 'append');
      result.add(b);
    }

    if (channels.length >= 300) result._index();
    return result;
  }

  if (channels.length < 300) return read();
  return Isolate.run(read);
}

extension Broadcasts on Box {
  Future<LiveDirectory> broadcast(
    J source, {
    bool userFile = false,
    RequestScope? scope,
  }) async {
    final defaults = <String, String>{
      ...requestHeaders(source['headers'] ?? source['header']),
      ...requestHeaders({
        'User-Agent': source['ua'],
        'Referer': source['referer'],
      }),
    };
    final address = str(source['url']);
    final channels = maps(source['channels']);
    var result = channels.isEmpty
        ? LiveDirectory()
        : await _inlineChannels(
            channels,
            address,
            defaults,
            str(source['name']),
          );
    scope?.check();
    var actual = address;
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
        raw = await get(
          address,
          scope: scope,
          extra: defaults,
          resolved: (url) => actual = url,
        );
      } else {
        raw = '';
      }
      scope?.check();
      if (raw.isNotEmpty) {
        final list = await _parsePlaylist(
          raw,
          actual,
          address.isEmpty ? defaults : scopedHeaders(address, actual, defaults),
        );
        scope?.check();
        if (result.stations.isEmpty) {
          result = list;
        } else {
          result.merge(list);
        }
      }
    } catch (_) {
      scope?.check();
      if (result.stations.isEmpty) rethrow;
    }
    final epg = str(source['epg'] ?? source['epgUrl']);
    if (epg.isNotEmpty) {
      if (userFile && !web(epg) && File(epg).isAbsolute) {
        result.attach(epg, const {}, local: true);
      } else {
        final url = _link(actual, epg);
        if (web(url)) result.attach(url, scopedHeaders(address, url, defaults));
      }
    }
    if (result.stations.isEmpty) throw const FormatException('未找到可用频道');
    return result;
  }
}
