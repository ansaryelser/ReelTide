import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';
import 'package:lpinyin/lpinyin.dart';

part 'comments.dart';
part 'playback.dart';
part 'requests.dart';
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
  return result;
}

class Box {
  J data = {};
  late File file;
  List<J> get sources => maps(data['sources']);
  List<J> get active => sources.where((s) => s['enabled'] != false).toList();
  List<J> get sites => [
    for (final s in active)
      for (final a in maps(s['sites']))
        {
          ...a,
          'uid': jsonEncode([s['path'], a['key'] ?? a['api']]),
          'source': s['path'],
          'name': a['name'] ?? a['key'] ?? a['api'],
        },
  ];
  List<J> get enabled => sites
      .where(
        (s) =>
            web(str(s['api'])) &&
            !(data['disabled'] as List? ?? []).contains(s['uid']),
      )
      .toList();
  List<J> get cms => enabled.where((s) => s['rules'] == null).toList();
  List<J> get sections {
    final result = <J>[];
    for (final src in active) {
      final ss = cms.where((a) => a['source'] == src['path']);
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
    final obj = parseConfig(txt, path);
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
          (h['header'] as Map).forEach((k, v) => out[str(k)] = str(v));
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
  }) async {
    final client = scope?.client() ?? HttpClient();
    Future<String> run() async {
      scope?.check();
      final req = await client.openUrl(
        post == null ? 'GET' : 'POST',
        Uri.parse(url),
      );
      headers(url).forEach(req.headers.set);
      extra?.forEach(req.headers.set);
      if (post != null) {
        req.headers.contentType = ContentType.json;
        if (token != null && token.isNotEmpty) {
          req.headers.set('Authorization', 'Bearer $token');
        }
        req.add(utf8.encode(jsonEncode(post)));
      }
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final sub = res.listen((_) {}, onError: (_) {});
        await sub.cancel();
        throw HttpException('HTTP ${res.statusCode}');
      }
      if (probe) {
        final mime = res.headers.contentType?.mimeType;
        if (mime == 'text/html' || mime == 'application/json') {
          throw const FormatException('返回页面或错误信息');
        }
        final first = await res.first;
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
      await for (final chunk in res) {
        bytes.add(chunk);
        if (bytes.length > 16000000) throw Exception('响应超过 16 MB');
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
    final rules = site['rules'];
    final template = rules is J && str(rules['search']).isNotEmpty
        ? str(rules['search'])
        : str(site['api']);
    final url = rules is J && ids.isNotEmpty
        ? ids
        : cmsUrl(template, {
            'ac': categories ? 'list' : 'detail',
            'pg': '$pg',
            if (wd.isNotEmpty) 'wd': wd,
            if (t.isNotEmpty) 't': t,
            if (ids.isNotEmpty) 'ids': ids,
          });
    if (!web(url)) throw Exception('无效地址');
    final key = jsonEncode([site['uid'], url, rules]);
    final now = DateTime.now();
    final cached = _cache.remove(key);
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
      final raw = await get(url, scope: scope);
      scope?.check();
      final obj = rules is J
          ? parseHtml(raw, url, rules, ids.isNotEmpty)
          : parseCms(raw);
      obj['list'] = [
        for (final v in maps(obj['list']))
          if (title(v).isNotEmpty && str(v['vod_id']).isNotEmpty)
            {
              ...v,
              'site': site,
              'vod_name': clean(title(v)),
              'vod_pic': absolute(url, v['vod_pic']),
            },
      ];
      if (_epoch == epoch && _loading[key] == future && raw.length <= 1500000) {
        final size = raw.length * 2;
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
    return {
      ...item,
      ...full,
      if (str(full['vod_pic']).isEmpty) 'vod_pic': item['vod_pic'],
      if (str(full['vod_year']).isEmpty) 'vod_year': item['vod_year'],
      if (item.containsKey('alternates')) 'alternates': item['alternates'],
    };
  }

  Future<ResolvedMedia> media(
    Episode episode,
    J? parser,
    J? video,
    String flag, {
    RequestScope? scope,
  }) async {
    scope?.check();
    final url = await resolve(episode.url, parser, scope: scope);
    return (url: url, headers: headers(url));
  }

  Future<Channels> channels(J source) async {
    final result = <String, Map<String, List<String>>>{};
    for (final channel in maps(source['channels'])) {
      final group = str(channel['group']).isEmpty
          ? str(source['name'])
          : str(channel['group']);
      final name = str(channel['name']);
      if (name.isEmpty) continue;
      final input = channel['urls'] ?? channel['url'];
      final urls = input is List ? input.map(str) : [str(input)];
      for (final u in urls) {
        if (web(u)) parseLive('$group,#genre#\n$name,$u', result);
      }
    }
    if (web(str(source['url']))) {
      try {
        parseLive(await get(source['url']), result);
      } catch (_) {
        if (result.isEmpty) rethrow;
      }
    }
    if (result.isEmpty) throw const FormatException('未找到可用频道');
    return result;
  }

  Future<String> resolve(String url, J? parser, {RequestScope? scope}) async {
    if (!web(url)) throw Exception('仅支持 HTTP(S) 地址');
    if (parser != null) {
      final base = str(parser['url']);
      final enc = Uri.encodeComponent(url);
      final res = jsonDecode(
        await get(
          base.contains('{url}') ? base.replaceAll('{url}', enc) : base + enc,
          scope: scope,
        ),
      );
      final value = res is J
          ? (res['url'] ??
                (res['data'] is J ? res['data']['url'] : res['data']))
          : res;
      final u = str(value);
      if (!web(u)) throw Exception('解析未返回有效播放地址');
      return u;
    }
    if (RegExp(
      r'\.(m3u8|mp4|flv|ts|mkv|mpd|webm|mov)([?#]|$)',
      caseSensitive: false,
    ).hasMatch(url)) {
      return url;
    }
    if (RegExp(r'\.html?([?#]|$)|/play/', caseSensitive: false).hasMatch(url)) {
      final page = (await get(url, scope: scope)).replaceAll(r'\/', '/');
      final match = RegExp(
        r'''https?://[^'"\s<>]+?\.(?:m3u8|mp4|flv)(?:\?[^'"\s<>]*)?''',
        caseSensitive: false,
      ).firstMatch(page);
      if (match != null) return match[0]!;
    }
    return url;
  }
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
          rules[e.key] = e.key == 'search' ? url(value) : value;
        }
      }
    }
    sites.add({
      ...s,
      'name': str(s['name']).isEmpty ? key : str(s['name']),
      'key': key,
      'api': api,
      'rules': rules.isEmpty ? null : rules,
    });
  }
  final lives = <J>[];
  final entries = obj['lives'];
  if (entries is List) {
    for (final entry in entries) {
      final l = entry is String ? <String, dynamic>{'url': entry} : entry;
      if (l is! J) continue;
      if (web(url(l['url'])) || maps(l['channels']).isNotEmpty) {
        lives.add({...l, 'url': url(l['url'])});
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
  final names = str(v['vod_play_from']).split(r'$$$');
  final groups = str(v['vod_play_url']).split(r'$$$');
  final result = <Line>[];
  for (final (i, g) in groups.indexed) {
    final eps = <Episode>[];
    for (final s in g.split('#')) {
      final k = web(s) ? -1 : s.indexOf(r'$');
      final url = s.substring(k + 1).trim();
      if (web(url)) {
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
  String group = '其他', name = '';
  for (final row in const LineSplitter().convert(raw)) {
    final s = row.trim();
    if (s.toUpperCase().startsWith('#EXTGRP:')) {
      group = s.substring(8).trim();
      continue;
    }
    if (s.toUpperCase().startsWith('#EXTINF')) {
      final attrs = RegExp(
        r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
        caseSensitive: false,
      ).allMatches(s);
      final tags = {
        for (final m in attrs) m[1]!.toLowerCase(): (m[2] ?? m[3]!).trim(),
      };
      group = (tags['group-title'] ?? '').isEmpty ? '其他' : tags['group-title']!;
      final split = s.indexOf(',', attrs.isEmpty ? 0 : attrs.last.end);
      name = split < 0 ? '' : s.substring(split + 1).trim();
      if (name.isEmpty) name = tags['tvg-name'] ?? '';
      continue;
    }
    if (s.startsWith('#') || s.isEmpty) continue;
    var link = s;
    if (!web(s) && s.contains(',')) {
      name = s.split(',').first.trim();
      link = s.substring(s.indexOf(',') + 1).trim();
      if (link.contains('#genre#')) {
        group = name;
        name = '';
        continue;
      }
    }
    if (name.isEmpty) continue;
    for (final u in link.split('#')) {
      final url = u.split(r'$').first.trim();
      if (!web(url)) continue;
      final urls = ((out[group] ??= {})[name] ??= []);
      if (!urls.contains(url)) urls.add(url);
    }
    name = '';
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
    final key = merge && normalized(v).isNotEmpty ? normalized(v) : id;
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
