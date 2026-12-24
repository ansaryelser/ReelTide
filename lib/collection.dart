part of 'core.dart';

enum WorkMatch { different, tentative, confirmed }

String _idField(J v, String key) {
  final s = str(v[key]);
  return s == '0' || s == '未知' || s == '暂无' ? '' : s;
}

final _seasonSuffix = RegExp(
  r'\s*(?:第\s*([一二三四五六七八九十\d]+)\s*季|[sS]\s*0*(\d{1,2}))\s*$',
);
({String name, String season}) _series(J v) {
  final t = title(v);
  final m = _seasonSuffix.firstMatch(t);
  final value = _idField(v, 'vod_season');
  var number = value.isNotEmpty ? value : m?[1] ?? m?[2] ?? '';
  number = number.replaceAll(RegExp('[第季 ]'), '');
  const digits = '零一二三四五六七八九';
  if (RegExp(r'^[一二三四五六七八九]?十[一二三四五六七八九]?$').hasMatch(number)) {
    final parts = number.split('十');
    number =
        '${(parts.first.isEmpty ? 1 : digits.indexOf(parts.first)) * 10 + (parts.last.isEmpty ? 0 : digits.indexOf(parts.last))}';
  } else if (number.length == 1 && digits.contains(number)) {
    number = digits.indexOf(number).toString();
  }
  return (
    name: _term(m == null ? t : t.substring(0, m.start)),
    season: int.tryParse(number)?.toString() ?? number,
  );
}

/// An exact external ID may reconcile an alternate title. A conflicting year,
/// season or ID always wins over a visual title match.
WorkMatch matchSubject(J entry, J candidate) {
  if (extraClip(candidate) || candidate['folder'] == true) {
    return WorkMatch.different;
  }
  final a = _series(entry), b = _series(candidate);
  final source = _idField(entry, 'vod_douban_id'),
      target = _idField(candidate, 'vod_douban_id');
  final x = _idField(entry, 'vod_year'), y = _idField(candidate, 'vod_year');
  final sameId = source.isNotEmpty && source == target;
  if (source.isNotEmpty && target.isNotEmpty && !sameId ||
      a.season.isNotEmpty && b.season.isNotEmpty && a.season != b.season ||
      x.isNotEmpty && y.isNotEmpty && x != y ||
      a.name.isEmpty ||
      b.name.isEmpty) {
    return WorkMatch.different;
  }
  if (sameId) return WorkMatch.confirmed;
  if (a.name != b.name && _term(str(entry['original_title'])) != b.name) {
    return WorkMatch.different;
  }
  final kind = categoryName(str(entry['type_name'])),
      other = categoryName(str(candidate['type_name']));
  const known = {'电影', '电视剧', '综艺', '动漫', '纪录片'};
  if (kind != other && known.contains(kind) && known.contains(other)) {
    return WorkMatch.different;
  }
  if (a.season != b.season ||
      x.isNotEmpty && y.isEmpty ||
      x.isEmpty && (source.isNotEmpty || y.isNotEmpty)) {
    return WorkMatch.tentative;
  }
  return WorkMatch.confirmed;
}

String _names(dynamic values) {
  if (values is List) {
    return values
        .take(20)
        .map((v) => str(v is J ? v['name'] : v))
        .where((s) => s.isNotEmpty)
        .join(' / ');
  }
  return str(values);
}

double scoreOf(J item) {
  final value = double.tryParse(str(item['vod_score'])) ?? 0;
  return value > 0 && value <= 10 ? value : 0;
}

int _timestamp(J item) {
  for (final k in ['vod_time', 'vod_time_add', 'vod_pubdate', 'vod_year']) {
    final raw = str(item[k]);
    final n = int.tryParse(raw);
    if (n != null && n > 100000000) return n < 100000000000 ? n * 1000 : n;
    if (raw.isEmpty) continue;
    final d = DateTime.tryParse(
      RegExp(r'^\d{4}$').hasMatch(raw) ? '$raw-01-01' : raw,
    );
    if (d != null) return d.millisecondsSinceEpoch;
  }
  return 0;
}

typedef Boards = Map<String, List<J>>;

/// Import metadata only. Never forward supplied API fields, play links,
/// subscription settings or request headers to a player or a search site.
Boards readBoards(String raw, {String base = ''}) {
  final json = jsonDecode(raw);
  final root = json is J && json['data'] != null ? json['data'] : json;
  final result = <String, List<J>>{};
  int count = 0;
  void read(dynamic section, String name) {
    if (count >= 3500 || result.length >= 40) return;
    final items = section is J
        ? section['subjects'] ??
              section['items'] ??
              section['list'] ??
              section['data']
        : section;
    if (items is! List) return;
    final board = name.isEmpty ? '我的榜单' : name;
    final entries = result[board] ??= <J>[];
    final seen = {for (final v in entries) str(v['vod_id'])};
    for (final record in maps(items)) {
      if (count >= 3500) break;
      final data = record['subject'] is J ? record['subject'] as J : record;
      final value = clean(data['title'] ?? data['vod_name'] ?? data['name']);
      if (value.isEmpty) continue;
      final year = str(data['year'] ?? data['vod_year']);
      final season = str(data['season'] ?? data['vod_season']);
      final dbid = str(
        data['vod_douban_id'] ??
            data['douban_id'] ??
            (record['subject'] != null ||
                    section is J && section['subjects'] != null ||
                    data['type'] == 'movie' ||
                    data['type'] == 'tv'
                ? data['id']
                : null),
      );
      final id = jsonEncode([dbid, value, year, season]);
      if (!seen.add(id)) continue;
      final images = data['images'] ?? data['pic'];
      final poster = images is J
          ? images['large'] ?? images['normal'] ?? images['medium']
          : images;
      final rating = data['rating'];
      final score = rating is J ? rating['value'] ?? rating['average'] : rating;
      final kind = data['type'] ?? data['subtype'];
      final category = str(
        data['type_name'] ??
            switch (kind) {
              'movie' => '电影',
              'tv' => '电视剧',
              _ => null,
            },
      );
      final total = number(
        data['episodes_count'] ?? data['episode_count'] ?? data['vod_total'],
        0,
        max: 100000,
      );
      final entry = <String, dynamic>{
        'site': {
          'uid': jsonEncode(['board', board]),
          'name': board,
          'source': 'board',
        },
        'vod_id': id,
        'vod_name': value,
        'original_title': str(data['original_title']),
        'vod_year': year,
        'vod_season': season,
        if (RegExp(r'^[1-9]\d{0,19}$').hasMatch(dbid)) 'vod_douban_id': dbid,
        'vod_pic': absolute(
          base,
          data['cover'] ?? data['cover_url'] ?? data['vod_pic'] ?? poster,
        ),
        'backdrop': absolute(base, data['backdrop'] ?? data['banner']),
        'vod_score': str(data['vod_score'] ?? data['rate'] ?? score),
        'vod_area': _names(data['countries'] ?? data['vod_area']),
        'vod_director': _names(data['directors'] ?? data['vod_director']),
        'vod_actor': _names(
          data['casts'] ?? data['actors'] ?? data['vod_actor'],
        ),
        'vod_content': clean(
          data['summary'] ?? data['description'] ?? data['vod_content'],
        ),
        'vod_time': str(data['updated_at'] ?? data['vod_time']),
        'vod_remarks': str(
          data['vod_remarks'] ?? data['card_subtitle'] ?? data['subtitle'],
        ),
        'type_name': categoryName(category),
        if (total > 0) 'vod_total': total,
      };
      entries.add(entry);
      count++;
    }
    if (entries.isEmpty) result.remove(board);
  }

  if (root is J && root['channels'] != null) {
    for (final section in maps(root['channels'])) {
      read(section, str(section['name'] ?? section['title']));
    }
  }
  read(root, root is J ? str(root['name'] ?? root['title']) : '');
  if (result.isEmpty) throw const FormatException('没有可展示的作品，请检查列表字段');
  return result;
}

Future<Boards> _readBoards(String text, String url) async {
  if (text.length < 40000) return readBoards(text, base: url);
  return Isolate.run(() => readBoards(text, base: url));
}

extension BoardSources on Box {
  Future<Boards> boards(
    String location,
    String authorization,
    RequestScope scope,
  ) async {
    if (web(location)) {
      final uri = Uri.parse(location);
      if (authorization.isNotEmpty && uri.scheme != 'https') {
        throw const FormatException('授权榜单需要 HTTPS');
      }
      if (uri.userInfo.isNotEmpty) throw const FormatException('请使用单独的授权字段');
      var base = location;
      final response = await get(
        location,
        scope: scope,
        resolved: (address) => base = address,
        limit: 8000000,
        redirects: authorization.isEmpty,
        extra: {if (authorization.isNotEmpty) 'Authorization': authorization},
      );
      scope.check();
      return _readBoards(response, base);
    }
    final file = File(location);
    if (!file.isAbsolute || await file.length() > 8000000) {
      throw const FormatException('请指定小于 8 MB 的本地 JSON 文件');
    }
    final raw = await file.readAsString();
    scope.check();
    return _readBoards(raw, '');
  }
}

enum Ranking {
  picks('精选'),
  score('口碑榜'),
  recent('最近更新');

  final String name;
  const Ranking(this.name);
}

/// Interleave shelves so one high-volume site cannot monopolize the first
/// page. Tie-breaking follows subscription order, not completion timing.
List<J> combineShelves(Iterable<List<J>> sources) {
  final lists = sources.where((s) => s.isNotEmpty).toList();
  final items = <J>[];
  for (int n = 0; n < 80 && items.length < 1200; n++) {
    var more = false;
    for (final shelf in lists) {
      if (n >= shelf.length) continue;
      more = true;
      final v = shelf[n];
      if (v['folder'] != true && !extraClip(v) && title(v).isNotEmpty) {
        items.add(v);
      }
    }
    if (!more) break;
  }
  return mergeVideos(items);
}

List<J> rankWorks(
  List<J> entries,
  Ranking mode, {
  String channel = '',
  String query = '',
}) {
  final results = <({int index, J item, num sort})>[];
  for (final (i, item) in entries.indexed) {
    if (channel.isNotEmpty && categoryName(str(item['type_name'])) != channel) {
      continue;
    }
    if (query.isNotEmpty &&
        !titleIndex.matches(title(item), query) &&
        !str(item['vod_actor']).contains(query)) {
      continue;
    }
    final sort = switch (mode) {
      Ranking.picks => -i,
      Ranking.score => scoreOf(item),
      Ranking.recent => _timestamp(item),
    };
    if (mode != Ranking.picks && sort == 0) continue;
    results.add((item: item, index: i, sort: sort));
  }
  if (mode != Ranking.picks) {
    results.sort(
      (a, b) => a.sort == b.sort
          ? a.index.compareTo(b.index)
          : b.sort.compareTo(a.sort),
    );
  }
  return results.map((e) => e.item).toList();
}
