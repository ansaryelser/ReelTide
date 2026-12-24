part of 'core.dart';

/// Cross-site identity is limited to known alternatives. A title alone never
/// transfers a user's progress to another work.
bool compatibleWork(J a, J b) {
  final name = normalized(a);
  if (name.isEmpty || name != normalized(b)) return false;
  for (final field in ['vod_year', 'vod_season', 'vod_douban_id']) {
    final x = str(a[field]), y = str(b[field]);
    if (x.isNotEmpty && y.isNotEmpty && x != '0' && y != '0' && x != y) {
      return false;
    }
  }
  final x = categoryName(str(a['type_name']));
  final y = categoryName(str(b['type_name']));
  const distinct = {'电影', '电视剧', '动漫', '综艺', '纪录片'};
  return x == y || !distinct.contains(x) || !distinct.contains(y);
}

bool sameWork(J a, J b) {
  if (!compatibleWork(a, b)) return false;
  final external = _idField(a, 'vod_douban_id');
  if (external.isNotEmpty &&
      external == _idField(b, 'vod_douban_id') &&
      _idField(a, 'vod_season') == _idField(b, 'vod_season')) {
    return true;
  }
  final ids = {
    uid(a),
    for (final alt in maps(a['alternates']))
      if (alt['site'] is J) uid(alt),
  };
  return ids.contains(uid(b)) ||
      maps(
        b['alternates'],
      ).any((alt) => alt['site'] is J && ids.contains(uid(alt)));
}

String workKey(J v) {
  final ids = [
    uid(v),
    for (final alt in maps(v['alternates']))
      if (alt['site'] is J && compatibleWork(v, alt)) uid(alt),
  ]..sort();
  return ids.first;
}

final _numbered = RegExp(
  r'^(?:第|ep?|episode)?\s*0*(\d{1,6})\s*(?:集|话|期|回)?$',
  caseSensitive: false,
);
final _seasonEpisode = RegExp(r'^s0*(\d+)e0*(\d+)$', caseSensitive: false);
final _filmQuality = RegExp(
  r'^(?:正片|全片|国语|原声|中字|高清|超清|蓝光|hd|bd|fhd|uhd|4k|(?:480|576|720|1080|2160)p)(?:中字|国语|版|高清|[0-9]+p)?$',
  caseSensitive: false,
);

String episodeKey(String name) {
  final s = name.trim().toLowerCase();
  final match = _numbered.firstMatch(s);
  if (match != null) return match[1]!;
  final se = _seasonEpisode.firstMatch(s);
  if (se != null) return 's${se[1]}e${se[2]}';
  return _filmQuality.hasMatch(s) ? 'movie:full' : s;
}

int? exactEpisode(List<Episode> entries, String name) {
  final token = episodeKey(name);
  if (token.isEmpty) return null;
  int? found;
  for (final (i, e) in entries.indexed) {
    if (episodeKey(e.name) != token) continue;
    if (found != null) return null;
    found = i;
  }
  return found;
}

/// Only count numbers observed in a playlist. Do not synthesize intermediate
/// episodes from the highest number, or treat trailers as episodes.
List<int> catalogueNumbers(Iterable<Line> routes, {int? total}) {
  final list = routes.toList();
  return _catalogue(
    list,
    Iterable<int>.generate(list.length),
    null,
    total,
  ).keys.toList();
}

typedef PlayTarget = ({int line, int index});

/// One vote per site even if it publishes duplicate quality tracks. Omit
/// only isolated, unsupported jumps far above an established sequence.
/// Manual per-line selection still exposes the original playlist.
Map<int, PlayTarget> _catalogue(
  List<Line> routes,
  Iterable<int> order,
  List<String>? sources,
  int? total,
) {
  final targets = <int, PlayTarget>{};
  final voters = <int, Set<String>>{};
  for (final l in order) {
    final unique = <int, int?>{};
    for (final (i, episode) in routes[l].episodes.indexed) {
      final n = int.tryParse(episodeKey(episode.name));
      if (n == null || n <= 0 || total != null && n > total) continue;
      unique[n] = unique.containsKey(n) ? null : i;
    }
    final site = sources?[l] ?? '$l';
    for (final pair in unique.entries) {
      if (pair.value == null) continue;
      targets[pair.key] ??= (line: l, index: pair.value!);
      (voters[pair.key] ??= <String>{}).add(site);
    }
  }
  final sorted = targets.keys.toList()..sort();
  final result = <int, PlayTarget>{};
  int previous = 0;
  for (final (i, n) in sorted.indexed) {
    final isolated = i + 1 >= sorted.length || sorted[i + 1] - n > 2;
    final gap = n - previous;
    if (total == null &&
        result.length >= 2 &&
        voters[n]!.length == 1 &&
        isolated &&
        gap > 12 &&
        gap * 2 > previous) {
      continue;
    }
    result[n] = targets[n]!;
    previous = n;
  }
  return result;
}

class RouteStats {
  int starts = 0, failures = 0, stalls = 0;
  int? latency;
  int get score =>
      (starts > 0 ? 4000 : 0) -
      (latency ?? 0).clamp(0, 3500) -
      failures * 5000 -
      stalls * 2500;
}

/// Session-local, bounded and never written to disk. Only confirm after the
/// player actually rendered frames. A response containing a URL is insufficient.
class RouteMemory {
  final _stats = <String, RouteStats>{};
  final _last = <String, String>{};
  void clear() {
    _last.clear();
    _stats.clear();
  }

  String? preferred(String work) => _last[work];
  RouteStats? stats(String key) => _stats[key];
  RouteStats _get(String key) {
    final current = _stats.remove(key);
    if (_stats.length >= 512) _stats.remove(_stats.keys.first);
    return _stats[key] = current ?? RouteStats();
  }

  void success(String work, String route, int ms, {bool remember = true}) {
    final s = _get(route);
    s.starts++;
    s.latency = s.latency == null ? ms : ((s.latency! * 3 + ms) / 4).round();
    if (s.failures > 0) s.failures--;
    if (s.stalls > 0) s.stalls--;
    if (!remember) return;
    _last.remove(work);
    if (_last.length >= 256) _last.remove(_last.keys.first);
    _last[work] = route;
  }

  void failure(String work, String route, {bool stalled = false}) {
    final stats = _get(route);
    if (stalled) {
      stats.stalls++;
    } else {
      stats.failures++;
    }
    if (_last[work] == route) _last.remove(work);
  }
}

final routeMemory = RouteMemory();

String routeKey(J? v, Line l) => jsonEncode([v?['site']?['uid'], l.name]);

/// Manual selection pins a line. Automatic selection never falls back to the
/// same array index if a source omits or reverses episodes.
class RoutePlan {
  final List<Line> routes;
  final List<String> keys;
  final String work;
  final RouteMemory memory;
  final List<String>? sources;
  RoutePlan(this.routes, this.keys, this.work, this.memory, {this.sources})
    : assert(routes.length == keys.length),
      assert(sources == null || sources.length == routes.length);

  /// Build the numbered catalogue in one pass per line. Keep non-numeric
  /// extras available in the per-line view instead of mixing them into totals.
  List<PlayTarget> catalogue(int preferred, {int? total}) {
    final order = [preferred, ...ranked().where((i) => i != preferred)];
    return _catalogue(routes, order, sources, total).values.toList();
  }

  List<int> ranked() {
    final first = memory.preferred(work);
    final order = List<int>.generate(routes.length, (i) => i);
    int score(int i) =>
        (memory.stats(keys[i])?.score ?? 0) + (first == keys[i] ? 10000 : 0);
    order.sort((a, b) {
      final diff = score(b) - score(a);
      return diff == 0 ? a.compareTo(b) : diff;
    });
    return order;
  }

  PlayTarget? find(
    String name, {
    required int prefer,
    Set<int> excluded = const {},
    bool pinned = false,
    bool live = false,
  }) {
    for (final i in [
      prefer,
      if (!pinned) ...ranked().where((i) => i != prefer),
    ]) {
      if (excluded.contains(i) || routes[i].episodes.isEmpty) continue;
      final index = live ? 0 : exactEpisode(routes[i].episodes, name);
      if (index != null) return (line: i, index: index);
    }
    return null;
  }

  PlayTarget? adjacent(
    int line,
    int index,
    int delta, {
    bool pinned = false,
    bool automatic = false,
    int? total,
  }) {
    final list = routes[line].episodes;
    final key = episodeKey(list[index].name);
    final n = int.tryParse(key);
    final se = _seasonEpisode.firstMatch(key);
    if (n != null || se != null) {
      final number = n ?? int.tryParse(se![2]!);
      if (number == null ||
          number + delta < 1 ||
          automatic && total != null && number + delta > total) {
        return null;
      }
      final next = n != null ? '${n + delta}' : 's${se![1]}e${number + delta}';
      return find(next, prefer: line, pinned: pinned);
    }
    if (automatic) return null;
    final i = index + delta;
    return i >= 0 && i < list.length ? (line: line, index: i) : null;
  }
}

enum PlayFailure {
  offline,
  timeout,
  denied,
  missing,
  unsupported,
  decode,
  stalled,
  other,
}

PlayFailure playbackFailure(Object e) {
  final s = e.toString().toLowerCase();
  if (e is TimeoutException || s.contains('timed out')) {
    return PlayFailure.timeout;
  }
  if (e is SocketException ||
      s.contains('network') ||
      s.contains('connection')) {
    return PlayFailure.offline;
  }
  if (RegExp(r'401|403|forbidden|unauthorized').hasMatch(s)) {
    return PlayFailure.denied;
  }
  if (RegExp(r'404|410|not found').hasMatch(s)) return PlayFailure.missing;
  if (RegExp(r'codec|decode|decoder').hasMatch(s)) return PlayFailure.decode;
  if (e is FormatException ||
      s.contains('format') ||
      s.contains('unsupported')) {
    return PlayFailure.unsupported;
  }
  return PlayFailure.other;
}

String failureHint(PlayFailure f) => switch (f) {
  PlayFailure.offline => '无法连接站点，请检查网络',
  PlayFailure.timeout => '等待媒体画面超时',
  PlayFailure.denied => '站点拒绝访问，请刷新地址或检查授权',
  PlayFailure.missing => '当前剧集的播放地址已失效',
  PlayFailure.unsupported => '未识别到支持的媒体格式',
  PlayFailure.decode => '视频解码失败，可以尝试外部播放',
  PlayFailure.stalled => '媒体数据中断，播放无法继续',
  PlayFailure.other => '本次播放失败，请检查线路或解析接口',
};

class RetryBudget {
  final tried = <int>{};
  final retried = <int>{};
  void reset() {
    tried.clear();
    retried.clear();
  }

  bool allowReconnect(int line, PlayFailure reason) {
    return !{
          PlayFailure.denied,
          PlayFailure.missing,
          PlayFailure.unsupported,
          PlayFailure.decode,
        }.contains(reason) &&
        retried.add(line);
  }
}

typedef ResolvedMedia = ({String url, Map<String, String> headers});

class NextMedia {
  final PlayTarget target;
  final String input;
  final DateTime created;
  final ResolvedMedia media;
  final Variants variants;
  NextMedia(this.target, this.input, this.media, [this.variants = const {}])
    : created = DateTime.now();
  bool matches(PlayTarget t, String url, DateTime now) =>
      t == target &&
      url == input &&
      now.difference(created) < const Duration(minutes: 2);
}

class PlaybackCues {
  final int head, tail;
  const PlaybackCues(this.head, this.tail);
  factory PlaybackCues.read(J data) {
    if (data['skip'] != true) return const PlaybackCues(0, 0);
    return PlaybackCues(
      number(data['intro'], 0, min: 0, max: 600),
      number(data['outro'], 0, min: 0, max: 600),
    );
  }
  bool usable(int duration) => duration > head + tail + 5;
  int start(int resume, int duration) =>
      usable(duration) && resume < head ? head : resume;
  bool atEnd(int seconds, int duration) =>
      tail > 0 && seconds > 0 && usable(duration) && seconds >= duration - tail;
  bool canPreload(int seconds, int duration) =>
      duration > 0 &&
      seconds > 0 &&
      seconds + 30 + (usable(duration) ? tail : 0) >= duration &&
      seconds < duration;
}
