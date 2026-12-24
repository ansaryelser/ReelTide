import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html;
import 'package:html/dom.dart' as dom;
import 'package:xml/xml.dart';
import 'package:lpinyin/lpinyin.dart';

part 'adapters.dart';
part 'audit.dart';
part 'broadcast.dart';
part 'bridge.dart';
part 'bundles.dart';
part 'guide.dart';
part 'media_links.dart';
part 'offline.dart';
part 'vod_playlist.dart';
part 'collection.dart';
part 'comments.dart';
part 'cast.dart';
part 'playback.dart';
part 'requests.dart';
part 'rules.dart';
part 'rule_data.dart';
part 'search.dart';
part 'tuning.dart';

typedef J = Map<String, dynamic>;
String str(dynamic v) => v?.toString().trim() ?? '';
List<J> maps(dynamic v) => v is List ? v.whereType<J>().toList() : [];
bool off(dynamic v) =>
    v == false ||
    v == 0 ||
    ['0', 'false', 'no', 'off'].contains(str(v).toLowerCase());
bool web(String url) {
  if (!url.toLowerCase().startsWith('http')) return false;
  final uri = Uri.tryParse(url);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

String clean(dynamic v) {
  final raw = str(v);
  if (!raw.contains('<') && !raw.contains('&')) return raw;
  return html.parseFragment(raw).text?.trim() ?? '';
}

String absolute(String base, dynamic path) {
  if (str(path).isEmpty) return '';
  try {
    final url = Uri.parse(base).resolve(str(path)).toString();
    return web(url) ? url : '';
  } on FormatException {
    return '';
  }
}

int number(dynamic value, int fallback, {int min = 1, int max = 120}) {
  final n = int.tryParse(str(value));
  return n != null && n >= min && n <= max ? n : fallback;
}

String friendly(Object e) {
  if (e is TimeoutException) return '请求超时，请检查网络后重试';
  if (e is SocketException) return '无法连接站点，请检查网络或切换线路';
  if (e is HandshakeException) return '无法建立安全连接';
  if (e is FormatException) return '数据格式不正确 · ${e.message}';
  if (e is FileSystemException) return '文件无法读写，请检查路径与权限';
  if (e is HttpException) return '站点返回 ${e.message}';
  return e.toString().replaceFirst('Exception: ', '');
}

bool sameVideo(J a, J b) =>
    a['site']['uid'] == b['site']['uid'] &&
    str(a['vod_id']) == str(b['vod_id']);
String uid(J v) => jsonEncode([v['site']['uid'], str(v['vod_id'])]);
String title(J v) => str(v['vod_name']);
final _titleSeparators = RegExp(r'[\s·：:，,！!_-]');
String normalized(J v) =>
    title(v).toLowerCase().replaceAll(_titleSeparators, '');
const bundled = 'asset:public';
const defaultAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0.0.0 Safari/537.36';

/// Avoid storing complete CMS responses, alternate playlists or signed media URLs.
J libraryEntry(J v) {
  final result = <String, dynamic>{
    for (final k in [
      'site',
      'vod_id',
      'vod_name',
      'vod_pic',
      'vod_year',
      'vod_remarks',
      'type_name',
      'vod_score',
      'episode',
      'line',
      'position',
      'ratio',
      'duration',
      'watchedAt',
      'vod_season',
      'vod_douban_id',
      'routeKey',
    ])
      if (v[k] != null) k: v[k],
  };
  if (maps(v['alternates']).length > 1) {
    result['alternates'] = [
      for (final alt in maps(v['alternates']))
        {
          for (final k in [
            'site',
            'vod_id',
            'vod_name',
            'vod_pic',
            'vod_year',
            'vod_season',
            'vod_douban_id',
            'type_name',
          ])
            if (alt[k] != null) k: alt[k],
        },
    ];
  }
  for (final item in [result, ...maps(result['alternates'])]) {
    final site = item['site'];
    if (site is J) {
      item['site'] = <String, dynamic>{
        for (final k in [
          'uid',
          'source',
          'key',
          'name',
          if (site['source'] == null) 'api',
        ])
          if (site[k] != null) k: site[k],
      };
    }
  }
  return result;
}

class Box {
  J data = {};
  late File file;
  List<J> get sources => maps(data['sources']);
  List<J> get active => sources.where((s) => s['enabled'] != false).toList();
  final _grants = <String, DeviceGrant>{};
  List<J> get sites => connectedSites;
  List<J> get unpairedSites => [
    for (final s in maps(data['mySites']))
      {
        ...s,
        'source': 'user',
        'uid': jsonEncode(['user', str(s['key'])]),
        'manual': true,
      },
    for (final s in active)
      for (final a in maps(s['sites']))
        {
          ...a,
          'manual': false,
          'uid': jsonEncode([s['path'], a['key'] ?? a['api']]),
          'source': s['path'],
          'name': a['name'] ?? a['key'] ?? a['api'],
        },
  ];
  List<J> get enabled => sites
      .where(
        (s) =>
            siteIssue(s) == null &&
            !(data['disabled'] as List? ?? []).contains(s['uid']),
      )
      .toList();
  List<J> get cms => enabled
      .where(
        (s) => classify(s) == SiteKind.paired
            ? _grants[s['uid']]?.actions.contains('home') == true
            : classify(s) != SiteKind.html ||
                  str(s['rules']?['home']).isNotEmpty,
      )
      .toList();
  List<J> get sections {
    final catalogue = cms;
    final result = <J>[
      for (final s in catalogue.where(
        (e) =>
            (e['manual'] == true || e['source'] == 'device') &&
            e['home'] == true,
      ))
        {'title': s['name'], 'site': s},
    ];
    for (final src in active) {
      final ss = catalogue.where((a) => a['source'] == src['path']);
      final cfg = src['tvboxDesktop'];
      final rows = maps(
        cfg is Map && cfg['home'] is Map ? cfg['home']['sections'] : null,
      );
      for (final r in rows) {
        final site = ss
            .where((a) => [a['key'], a['name']].contains(r['site']))
            .firstOrNull;
        if (site != null) result.add({...r, 'site': site});
      }
      if (rows.isEmpty) {
        for (final s in ss) {
          result.add({'title': "${s['name']} · 最近更新", 'site': s});
        }
      }
    }
    return result;
  }

  final _cache = <String, ({DateTime expires, J value, int size})>{};
  final _loading = <String, Future<J>>{};
  final _scoped = <Future<J>>{};
  int _size = 0, _epoch = 0;
  int get cachedCount => _cache.length;
  void invalidate() {
    _expireGrants();
    _epoch++;
    titleIndex.clear();
    _cache.clear();
    _loading.clear();
    _size = 0;
  }

  int get parallel => number(data['parallel'], 6, max: 32);
  String? recoveryNotice;
  Future<void> init() async {
    final dir = File(Platform.resolvedExecutable).parent.path;
    file = File('$dir/data/tvbox.json');
    try {
      file.parent.createSync(recursive: true);
      File('$dir/data/.tvbox-write')
        ..writeAsStringSync('')
        ..deleteSync();
    } on FileSystemException {
      final local = Platform.environment['LOCALAPPDATA'];
      final legacy = File('$local/TVBoxFlutter/tvbox.json');
      final current = File('$local/ReelTide/tvbox.json');
      file = !current.existsSync() && legacy.existsSync() ? legacy : current;
      file.parent.createSync(recursive: true);
    }
    await readStore();
  }

  Future<void> readStore() async {
    final temp = File('${file.path}.tmp');
    if (!file.existsSync() && temp.existsSync()) {
      await temp.rename(file.path);
    }
    if (!file.existsSync()) {
      await sync(bundled);
      return;
    }
    try {
      final stored = jsonDecode(await file.readAsString());
      if (stored is! J ||
          stored['sources'] != null && stored['sources'] is! List) {
        throw const FormatException('无效的本地数据');
      }
      data = stored;
      if (data['disabled'] is! List) data['disabled'] = [];
      data['parallel'] = number(data['parallel'], 6, max: 32);
      data['timeout'] = number(data['timeout'], 15);
      for (final key in ['history', 'favorites']) {
        final valid = maps(
          data[key],
        ).where((v) => v['site'] is J && v['vod_id'] != null);
        data[key] = [
          for (final v in valid)
            libraryEntry({
              ...v,
              if (key == 'history')
                'ratio': (double.tryParse(str(v['ratio'])) ?? 0).clamp(
                  0.0,
                  1.0,
                ),
            }),
        ];
      }
    } on FormatException {
      final backup =
          '${file.path}.damaged-${DateTime.now().millisecondsSinceEpoch}';
      await file.rename(backup);
      recoveryNotice = '本地数据格式异常，原文件已保留至 $backup';
      data = {};
      await sync(bundled);
    }
  }

  void save() {
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(data), flush: true);
    tmp.renameSync(file.path);
  }

  void record(String key, J item, {bool remove = false}) {
    final arr = maps(data[key])
      ..removeWhere(
        (e) => sameVideo(e, item) || (key == 'history' && sameWork(e, item)),
      );
    if (!remove) {
      final entry = libraryEntry(item);
      if (key == 'history' && entry['alternates'] == null) {
        final known = find(key, item)?['alternates'];
        if (maps(known).length > 1) entry['alternates'] = known;
      }
      arr.insert(0, entry);
    }
    final old = data[key];
    data[key] = key == 'history' ? arr.take(300).toList() : arr;
    try {
      save();
    } on FileSystemException {
      data[key] = old;
      rethrow;
    }
  }

  J? find(String key, J item) => maps(data[key])
      .where(
        (a) => sameVideo(a, item) || (key == 'history' && sameWork(a, item)),
      )
      .firstOrNull;
  Future<void> sync(String path, {String? old, String? alias}) async {
    final txt = path == bundled
        ? await rootBundle.loadString('assets/public-sources.json')
        : web(path)
        ? await get(path)
        : await File(path).readAsString();
    final obj = await subscription(txt, path);
    final list = sources;
    final i = list.indexWhere((s) => s['path'] == (old ?? path));
    if (old != null && i < 0) return;
    if (old != null && old != path && list.any((s) => s['path'] == path)) {
      throw Exception('该订阅已存在');
    }
    final prev = i < 0 ? <String, dynamic>{} : list[i];
    final entry = {
      ...obj,
      'path': path,
      'alias': alias ?? prev['alias'],
      'enabled': prev['enabled'] ?? true,
      'updated': DateTime.now().toString().substring(0, 16),
    };
    if (i < 0) {
      list.add(entry);
    } else {
      list[i] = entry;
    }
    final previous = data['sources'];
    data['sources'] = list;
    try {
      save();
    } on FileSystemException {
      data['sources'] = previous;
      rethrow;
    }
    invalidate();
  }

  Map<String, String> headers(String url) {
    final uri = Uri.parse(url);
    final out = {
      'User-Agent': str(data['ua']).isEmpty ? defaultAgent : str(data['ua']),
    };
    for (final s in active) {
      for (final h in maps(s['headers'])) {
        if ([uri.host, uri.authority].contains(h['host']) &&
            h['header'] is Map) {
          out.addAll(requestHeaders(h['header']));
        }
      }
    }
    return out;
  }

  Future<String> get(
    String url, {
    bool probe = false,
    J? post,
    String? token,
    RequestScope? scope,
    Map<String, String>? extra,
    bool gzipFile = false,
    bool redirects = true,
    void Function(String)? resolved,
    int limit = 16000000,
  }) async {
    final client = scope?.client() ?? HttpClient();
    Future<String> run() async {
      final opened = await _open(
        client,
        url,
        post: post,
        token: token,
        scope: scope,
        extra: extra,
        redirects: redirects,
      );
      final res = opened.response, trace = opened.trace;
      resolved?.call(opened.uri.toString());
      if (probe) {
        final mime = res.headers.contentType?.mimeType;
        if (mime == 'text/html' || mime == 'application/json') {
          throw const FormatException('返回页面或错误信息');
        }
        final first = await res.first;
        trace?.bytes = first.length;
        final prefix = ascii
            .decode(first.take(64).toList(), allowInvalid: true)
            .trimLeft()
            .toLowerCase();
        if (first.isEmpty ||
            prefix.startsWith('<html') ||
            prefix.startsWith('<!doctype') ||
            prefix.startsWith('{"error"')) {
          throw const FormatException('未返回媒体数据');
        }
        return '正常';
      }
      final bytes = BytesBuilder(copy: false);
      final body =
          gzipFile &&
              res.compressionState !=
                  HttpClientResponseCompressionState.decompressed
          ? gzip.decoder.bind(res)
          : res;
      await for (final chunk in body) {
        bytes.add(chunk);
        trace?.bytes = bytes.length;
        if (bytes.length > limit) {
          throw Exception('响应超过 ${limit ~/ 1000000} MB');
        }
      }
      return utf8.decode(bytes.takeBytes(), allowMalformed: true);
    }

    // Only retry a transient read failure once, under the original deadline.
    // Do not replay POSTs, probes, bad certificates or HTTP 4xx responses.
    Future<String> read() async {
      try {
        return await run();
      } on IOException catch (e) {
        scope?.check();
        final temporary =
            e is SocketException ||
            e is HandshakeException &&
                e.message.contains('terminated during handshake') ||
            e is HttpException &&
                const ['HTTP 502', 'HTTP 503', 'HTTP 504'].contains(e.message);
        if (post != null || probe || !temporary) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 240));
        return run();
      }
    }

    try {
      return await read().timeout(
        Duration(seconds: probe ? 6 : number(data['timeout'], 15)),
      );
    } catch (_) {
      scope?.check();
      rethrow;
    } finally {
      if (scope != null) {
        scope.release(client);
      } else {
        client.close(force: true);
      }
    }
  }

  Future<J> fetch(
    J site, {
    String wd = '',
    String t = '',
    String ids = '',
    int pg = 1,
    bool categories = false,
    RequestScope? scope,
    bool force = false,
  }) async {
    scope?.check();
    if (site['_paired'] is _PairId) grantFor(site);
    final req = FeedRequest(wd, t, ids, pg, categories);
    final key = jsonEncode([site['uid'] ?? site['api'], req.query, categories]);
    final now = DateTime.now();
    final auditing = scope?.diagnostic == true;
    final cached = auditing ? null : _cache.remove(key);
    if (cached != null) {
      _size -= cached.size;
      if (!force && now.isBefore(cached.expires)) {
        _cache[key] = cached;
        _size += cached.size;
        return cached.value;
      }
    }
    final pending = _loading[key];
    if (pending != null &&
        !force &&
        scope == null &&
        !_scoped.contains(pending)) {
      return pending;
    }
    final epoch = _epoch;
    late final Future<J> future;
    Future<J> run() async {
      final result = await _feed(site, req, scope);
      scope?.check();
      final obj = result.data, url = result.base;
      obj['list'] = [
        for (final v in maps(obj['list']))
          if ((title(v).isNotEmpty || ids.isNotEmpty) &&
              (v['vod_id'] is String || v['vod_id'] is num) &&
              str(v['vod_id']).isNotEmpty)
            {
              // Preserve public metadata only. Route, session and history
              // fields are created locally, never supplied by the feed.
              for (final entry in v.entries)
                if ((entry.key.startsWith('vod_') ||
                        const {
                          'type_name',
                          'type_id',
                          'backdrop',
                          'banner',
                        }.contains(entry.key)) &&
                    (entry.value is String ||
                        entry.value is num ||
                        entry.value is bool))
                  entry.key: entry.value,
              if (v['folder'] == true && classify(site) == SiteKind.alist)
                'folder': true,
              'site': site,
              'vod_name': clean(title(v)),
              'vod_pic': absolute(url, v['vod_pic']),
            },
      ];
      if (!auditing &&
          _epoch == epoch &&
          _loading[key] == future &&
          result.length <= 1500000) {
        final size = result.length * 2;
        while (_cache.isNotEmpty &&
            (_size + size > 10000000 || _cache.length >= 48)) {
          _size -= _cache.remove(_cache.keys.first)!.size;
        }
        _cache[key] = (
          expires: now.add(
            Duration(
              seconds: categories
                  ? 600
                  : ids.isEmpty
                  ? 90
                  : 30,
            ),
          ),
          value: obj,
          size: size,
        );
        _size += size;
      }
      return obj;
    }

    future = run();
    if (auditing) return future;
    _loading[key] = future;
    if (scope != null) _scoped.add(future);
    try {
      return await future;
    } finally {
      _scoped.remove(future);
      if (identical(_loading[key], future)) _loading.remove(key);
    }
  }

  Future<J> details(J item, {bool force = false, RequestScope? scope}) async {
    final site = enabled
        .where((s) => s['uid'] == item['site']['uid'])
        .firstOrNull;
    if (site == null && item['site']['source'] != null) {
      throw Exception('此站点已停用或移除');
    }
    final result = await fetch(
      site ?? item['site'],
      ids: str(item['vod_id']),
      scope: scope,
      force: force,
    );
    final full = maps(
      result['list'],
    ).where((e) => str(e['vod_id']) == str(item['vod_id'])).firstOrNull;
    if (full == null) throw Exception('站点未返回该影片的详情');
    final resultItem = <String, dynamic>{
      ...item,
      ...full,
      if (title(full).isEmpty) 'vod_name': item['vod_name'],
      if (str(full['vod_pic']).isEmpty) 'vod_pic': item['vod_pic'],
      if (str(full['vod_year']).isEmpty) 'vod_year': item['vod_year'],
      if (item.containsKey('alternates')) 'alternates': item['alternates'],
    };
    final subject = item['_subject'];
    if (subject is J &&
        matchSubject(subject, resultItem) != WorkMatch.confirmed) {
      throw const FormatException('站点详情与榜单作品版本不一致');
    }
    return resultItem;
  }

  Future<ResolvedMedia> media(
    Episode episode,
    J? parser,
    J? video,
    String flag, {
    RequestScope? scope,
    Variants? qualities,
  }) => _links(episode, parser, video, flag, scope, qualities);

  Future<Channels> channels(J source) async => (await broadcast(source)).groups;

  Future<String> resolve(String url, J? parser, {RequestScope? scope}) async =>
      (await media((name: '', url: url), parser, null, '', scope: scope)).url;
}

/// Strip comments only outside JSON strings so that protocols and fragments
/// survive. Common TVBox files also contain trailing commas.
String relaxedJson(String raw) {
  final buffer = StringBuffer();
  bool quote = false, escaped = false;
  for (int i = 0; i < raw.length; i++) {
    final c = raw[i];
    if (quote) {
      buffer.write(c);
      if (escaped) {
        escaped = false;
      } else if (c == '\\') {
        escaped = true;
      } else if (c == '"') {
        quote = false;
      }
      continue;
    }
    if (c == '"') {
      quote = true;
    }
    if (c == '/' && i + 1 < raw.length) {
      if (raw[i + 1] == '/') {
        final end = raw.indexOf('\n', i + 2);
        if (end < 0) break;
        i = end;
        buffer.write('\n');
        continue;
      }
      if (raw[i + 1] == '*') {
        final end = raw.indexOf('*/', i + 2);
        if (end < 0) throw const FormatException('未闭合的注释');
        i = end + 1;
        buffer.write(' ');
        continue;
      }
    }
    buffer.write(c);
  }
  return buffer.toString().replaceAllMapped(
    RegExp(r'"(?:[^"\\]|\\.)*"|,\s*(?=[}\]])'),
    (m) => m[0]!.startsWith(',') ? '' : m[0]!,
  );
}

J parseConfig(String raw, String origin) {
  final text = raw.trim();
  dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    decoded = jsonDecode(relaxedJson(text));
  }
  if (decoded is! J) throw const FormatException('订阅应为 JSON 对象');
  final obj = decoded;
  String url(dynamic input) {
    final s = str(input);
    if (s.startsWith('//')) return 'https:$s';
    if (RegExp(r'^[a-zA-Z0-9._-]+\.[a-zA-Z]{2,}/').hasMatch(s)) {
      return 'https://$s';
    }
    if (web(origin) &&
        (s.startsWith('/') || s.startsWith('./') || s.startsWith('../'))) {
      return Uri.parse(
        origin,
      ).resolve(s).toString().replaceAll('%7B', '{').replaceAll('%7D', '}');
    }
    return s;
  }

  final used = <String>{};
  final sites = <J>[];
  for (final s in maps(obj['sites'])) {
    final api = url(s['api'] ?? s['url']);
    if (api.isEmpty) continue;
    final key = str(s['key']).isEmpty ? api : str(s['key']);
    if (!used.add(key)) continue;
    final rawRules = s['rules'] ?? s['rule'];
    final rules = <String, dynamic>{};
    if (rawRules is J) {
      for (final e in const {
        'list': ['list', 'vodList', 'listRule'],
        'name': ['name', 'vodName', 'title'],
        'link': ['link', 'vodLink', 'href'],
        'pic': ['pic', 'vodPic', 'image'],
        'remarks': ['remarks', 'vodRemarks', 'note'],
        'search': ['search', 'searchUrl'],
        'home': ['home', 'homeUrl'],
        'category': ['category', 'categoryUrl'],
        'detailName': ['detailName'],
        'detailContent': ['detailContent', 'content'],
        'playList': ['playList', 'playFrom'],
        'playItem': ['playItem', 'playUrl'],
      }.entries) {
        final value = e.value
            .map((p) => str(rawRules[p]))
            .where((v) => v.isNotEmpty)
            .firstOrNull;
        if (value != null) {
          rules[e.key] = const ['search', 'home', 'category'].contains(e.key)
              ? url(value)
              : value;
        }
      }
    }
    sites.add({
      ...s,
      'name': str(s['name']).isEmpty ? key : str(s['name']),
      'key': key,
      'api': api,
      if (s['ext'] is String &&
          RegExp(r'^(\/|\.\.?\/)').hasMatch(str(s['ext'])))
        'ext': url(s['ext']),
      'rules': classify(s) == SiteKind.rules && rawRules is J
          ? rawRules
          : rules.isEmpty
          ? null
          : rules,
    });
  }
  final lives = <J>[];
  final entries = obj['lives'];
  if (entries is List) {
    for (final entry in entries) {
      final l = entry is String ? <String, dynamic>{'url': entry} : entry;
      if (l is! J) continue;
      if (web(url(l['url'])) || maps(l['channels']).isNotEmpty) {
        lives.add({
          ...l,
          'url': url(l['url']),
          if (l['epg'] != null) 'epg': url(l['epg']),
        });
      }
    }
  }
  final parses = [
    for (final p in maps(obj['parses']))
      if (web(url(p['url']))) {...p, 'url': url(p['url'])},
  ];
  if (sites.isEmpty && lives.isEmpty && parses.isEmpty) {
    throw const FormatException('订阅没有可用的站点、直播或解析接口');
  }
  return {...obj, 'sites': sites, 'lives': lives, 'parses': parses};
}

String cmsUrl(String api, Map<String, String> query) {
  const aliases = {
    'kw': 'wd',
    'key': 'wd',
    'keyword': 'wd',
    'page': 'pg',
    'type': 't',
    'typeid': 't',
    'class': 't',
    'id': 'ids',
  };
  bool template = false, hasId = false;
  final url = api.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
    template = true;
    final k = aliases[m[1]] ?? m[1]!;
    if (k == 'ids') hasId = true;
    return Uri.encodeComponent(query[k] ?? '');
  });
  final uri = Uri.parse(url);
  if (template && (hasId || !query.containsKey('ids'))) return url;
  return uri
      .replace(
        queryParameters: {
          ...uri.queryParameters,
          if (template) 'ids': query['ids']! else ...query,
        },
      )
      .toString();
}

J parseCms(String raw) {
  if (!raw.trimLeft().startsWith('<')) {
    final decoded = jsonDecode(raw);
    final obj = decoded is J && decoded['list'] == null && decoded['data'] is J
        ? decoded['data']
        : decoded;
    if (obj is J &&
        [0, '0', -1, '-1'].contains(obj['code']) &&
        maps(obj['list']).isEmpty &&
        obj['class'] == null) {
      throw FormatException(
        str(obj['msg']).isEmpty ? '接口返回失败' : str(obj['msg']),
      );
    }
    if (obj is! J || obj['list'] is! List && obj['class'] is! List) {
      throw const FormatException('无效的 CMS 数据');
    }
    return obj;
  }
  final doc = XmlDocument.parse(raw);
  final list = doc.findAllElements('list').firstOrNull;
  if (list == null) throw const FormatException('缺少 XML 列表');
  J video(XmlElement e) {
    String val(String tag) => e.getElement(tag)?.innerText ?? '';
    final ls = e.findAllElements('dd');
    return {
      'vod_id': val('id'),
      'vod_name': val('name'),
      'vod_pic': val('pic'),
      'vod_year': val('year'),
      'vod_area': val('area'),
      'vod_content': val('des'),
      'vod_actor': val('actor'),
      'vod_director': val('director'),
      'vod_remarks': val('note'),
      'type_name': val('type'),
      'vod_play_from': ls.map((d) => d.getAttribute('flag')).join(r'$$$'),
      'vod_play_url': ls.map((d) => d.innerText).join(r'$$$'),
    };
  }

  return {
    'pagecount': list.getAttribute('pagecount'),
    'class': [
      for (final c in doc.findAllElements('ty'))
        {'type_id': c.getAttribute('id'), 'type_name': c.innerText},
    ],
    'list': list.findElements('video').map(video).toList(),
  };
}

J parseHtml(String raw, String url, J r, bool detail) {
  final doc = html.parse(raw);
  String abs(String? path) => absolute(url, path);
  if (detail) {
    final groups = doc.querySelectorAll(r['playList'] ?? '.playlist');
    return {
      'list': [
        {
          'vod_name':
              doc.querySelector(r['detailName'] ?? 'h1')?.text ??
              doc.querySelector('title')?.text,
          'vod_id': url,
          'vod_content': doc.querySelector(r['detailContent'] ?? 'p')?.text,
          'vod_play_url': groups
              .map(
                (g) => g
                    .querySelectorAll(r['playItem'] ?? 'a')
                    .map((a) => '${a.text}\$${abs(a.attributes["href"])}')
                    .join('#'),
              )
              .join(r'$$$'),
        },
      ],
    };
  }
  final nodes = doc.querySelectorAll(r['list'] ?? 'li');
  return {
    'list': [
      for (final n in nodes)
        {
          'vod_id': abs(n.querySelector(r['link'] ?? 'a')?.attributes['href']),
          'vod_name': n.querySelector(r['name'] ?? 'a')?.text,
          'vod_pic': abs(
            n.querySelector(r['pic'] ?? 'img')?.attributes['data-original'] ??
                n.querySelector(r['pic'] ?? 'img')?.attributes['data-src'] ??
                n.querySelector(r['pic'] ?? 'img')?.attributes['src'],
          ),
          'vod_remarks': n.querySelector(r['remarks'] ?? '.note')?.text,
        },
    ],
  };
}

typedef Episode = ({String name, String url});
typedef Line = ({String name, List<Episode> episodes});
List<Line> lines(J v) {
  final opaque = v['site'] is J && usesPlayApi(v['site']);
  final names = str(v['vod_play_from']).split(r'$$$');
  final groups = str(v['vod_play_url']).split(r'$$$');
  final result = <Line>[];
  for (final (i, g) in groups.indexed) {
    final eps = <Episode>[];
    for (final s in g.split('#')) {
      final k = web(s) ? -1 : s.indexOf(r'$');
      final url = s.substring(k + 1).trim();
      if (web(url) || opaque && url.isNotEmpty) {
        eps.add((
          name: k <= 0 ? '第 ${eps.length + 1} 集' : s.substring(0, k).trim(),
          url: url,
        ));
      }
    }
    if (eps.isNotEmpty) {
      result.add((
        name: i < names.length && names[i].isNotEmpty
            ? names[i]
            : '线路 ${i + 1}',
        episodes: eps,
      ));
    }
  }
  return result;
}

typedef Channels = Map<String, Map<String, List<String>>>;
void parseLive(String raw, Channels out) {
  for (final item in readPlaylist(raw).stations.values) {
    final group = out[item.group] ??= {};
    group[item.name] = {...?group[item.name], ...item.urls}.toList();
  }
}

String categoryName(String raw) {
  final s = raw.trim();
  if (['电影片', '电影'].contains(s)) return '电影';
  if (['连续剧', '电视剧', '剧集', '电视连续剧'].contains(s)) return '电视剧';
  if (['动画', '动漫片', '动漫'].contains(s)) return '动漫';
  if (['综艺片', '综艺'].contains(s)) return '综艺';
  if (['体育赛事', '体育'].contains(s)) return '体育';
  return s;
}

/// Keep native IDs per site. Parent nodes often return empty CMS lists.
Map<String, Map<String, String>> categoryTree(List<J> cats) {
  final names = {
    for (final c in cats) str(c['type_id']): categoryName(str(c['type_name'])),
  };
  final parents = cats.map((c) => str(c['type_pid'])).toSet();
  final result = <String, Map<String, String>>{};
  for (final c in cats) {
    final id = str(c['type_id']), pid = str(c['type_pid']);
    if (parents.contains(id) || id.isEmpty || names[id]!.isEmpty) continue;
    final group = names[pid] ?? '其他';
    (result[group] ??= {})[names[id]!] = id;
  }
  return result;
}

/// Match equivalent titles across sites but never combine distinct release
/// years, remakes or different entries from one provider.
List<J> mergeVideos(Iterable<J> items, {bool merge = true}) {
  final groups = <String, List<List<J>>>{};
  final ids = <String>{};
  final ordered = <List<J>>[];
  for (final v in items) {
    final id = uid(v);
    if (!ids.add(id)) continue;
    final key = merge && v['folder'] != true && normalized(v).isNotEmpty
        ? normalized(v)
        : id;
    final candidates = groups[key] ??= [];
    final group = candidates
        .where(
          (g) => !g.any((x) {
            return x['site']['uid'] == v['site']['uid'] ||
                !compatibleWork(x, v);
          }),
        )
        .firstOrNull;
    if (group == null) {
      final entry = [v];
      candidates.add(entry);
      ordered.add(entry);
    } else {
      group.add(v);
    }
  }
  return [
    for (final g in ordered) {...g.first, if (g.length > 1) 'alternates': g},
  ];
}

final hideClips = RegExp('解说|速看|预告|一口气看完|看电影|影视剪辑');
bool extraClip(J v) => hideClips.hasMatch('${title(v)} ${str(v['type_name'])}');

String episodeNumber(String name) => episodeKey(name);

int matchEpisode(List<Episode> episodes, String name, {int fallback = 0}) {
  final exact = episodes.indexWhere((e) => e.name == name);
  if (exact != -1) return exact;
  final token = episodeNumber(name);
  final n = episodes.indexWhere((e) => episodeNumber(e.name) == token);
  return n < 0 ? fallback.clamp(0, episodes.length - 1) : n;
}

int resumeSeconds(J? previous, Episode next) {
  if (previous == null ||
      episodeNumber(next.name) != episodeNumber(str(previous['episode']))) {
    return 0;
  }
  final ratio = double.tryParse(str(previous['ratio'])) ?? 0;
  return ratio >= 0.97
      ? 0
      : number(previous['position'], 0, min: 0, max: 864000);
}
