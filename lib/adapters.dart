part of 'core.dart';

enum SiteKind {
  cms('XML / JSON'),
  html('网页规则'),
  alist('AList'),
  remote('T4 服务'),
  cat('CatOpen 服务'),
  app('AppYs 接口'),
  rules('声明式规则'),
  script('脚本 / Spider'),
  paired('已配对服务'),
  unknown('未识别');

  final String label;
  const SiteKind(this.label);
}

SiteKind classify(J site) {
  if (site['_paired'] is _PairId) return SiteKind.paired;
  final api = str(site['api']).toLowerCase(),
      kind = str(site['adapter'] ?? site['type']).toLowerCase();
  if (kind == 'alist' || api.startsWith('csp_alist')) return SiteKind.alist;
  if (kind == 'catopen' || kind == 'cat') return SiteKind.cat;
  if (['appys', 'appysv2'].contains(kind) || api.startsWith('csp_appys')) {
    return SiteKind.app;
  }
  if (['4', 't4', 'drpys', 'drpyjs0', 'catvod'].contains(kind) && web(api)) {
    return SiteKind.remote;
  }
  if (['xbpq', 'xyq', 'xyqhiker', 'rule', 'drpy'].contains(kind) ||
      api.startsWith('csp_xbpq') ||
      api.startsWith('csp_xyq')) {
    return SiteKind.rules;
  }
  if (site['rules'] is J) return SiteKind.html;
  if (['3', 't3', 'python', 'js', 'jar', 'spider', 'catvod'].contains(kind) ||
      api.startsWith('csp_') ||
      RegExp(r'\.(?:js|jar|py)(?:$|[?])').hasMatch(api)) {
    return SiteKind.script;
  }
  if (web(api)) return SiteKind.cms;
  return SiteKind.unknown;
}

J siteOptions(J site) {
  final ext = site['ext'];
  if (ext is J) return ext;
  if (ext is String && ext.trimLeft().startsWith('{')) {
    try {
      final o = jsonDecode(relaxedJson(ext));
      if (o is J) return o;
    } on FormatException {
      /* Report unsupported configuration in the source list. */
    }
  }
  return {};
}

String siteBase(J site) {
  final direct = str(site['api']), ext = siteOptions(site);
  final explicit = str(
    ext['url'] ?? ext['baseUrl'] ?? ext['host'] ?? ext['server'],
  );
  if (web(direct)) return direct;
  if (web(explicit)) return explicit;
  if (web(str(site['ext']))) return str(site['ext']);
  return '';
}

String? siteIssue(J site) {
  switch (classify(site)) {
    case SiteKind.paired:
      return null;
    case SiteKind.script:
      return '需要绑定已授权的执行服务，订阅中的代码不会自动运行';
    case SiteKind.unknown:
      return '缺少可识别的站点接口';
    case SiteKind.rules:
      return ruleProblem(site);
    default:
      return web(siteBase(site)) ? null : '缺少 HTTP(S) 接口地址';
  }
}

class FeedRequest {
  final String wd, t, ids;
  final int pg;
  final bool categories;
  const FeedRequest(this.wd, this.t, this.ids, this.pg, this.categories);
  String get action => ids.isNotEmpty
      ? 'detail'
      : wd.isNotEmpty
      ? 'search'
      : t.isNotEmpty
      ? 'category'
      : 'home';
  Map<String, String> get query => {
    'ac': categories ? 'list' : 'detail',
    'pg': '$pg',
    if (wd.isNotEmpty) 'wd': wd,
    if (t.isNotEmpty) 't': t,
    if (ids.isNotEmpty) 'ids': ids,
  };
}

typedef FeedResult = ({J data, int length, String base});

Map<String, String> siteHeaders(J site, String url) {
  final base = siteBase(site);
  if (!web(url) ||
      !web(base) ||
      Uri.parse(base).origin != Uri.parse(url).origin) {
    return {};
  }
  final options = siteOptions(site);
  return requestHeaders(
    site['header'] ??
        site['headers'] ??
        options['headers'] ??
        options['header'],
  );
}

String appendEndpoint(String root, String suffix) {
  final base = Uri.parse(root);
  final path = base.path.replaceFirst(RegExp(r'/+$'), '');
  return base
      .replace(
        path: '$path/${suffix.replaceFirst(RegExp(r'^/+'), '')}',
        fragment: '',
      )
      .toString()
      .replaceFirst(RegExp(r'#$'), '');
}

Future<J> _parseSitePage(String raw, String base, J? rules, bool detail) async {
  J read() =>
      rules == null ? parseCms(raw) : parseHtml(raw, base, rules, detail);
  if (raw.length < 65536 && (rules == null || raw.length < 32768)) {
    return read();
  }
  return Isolate.run(read);
}

extension FeedAdapters on Box {
  Future<FeedResult> _feed(J site, FeedRequest req, RequestScope? scope) async {
    final issue = siteIssue(site);
    if (issue != null) throw FormatException(issue);
    final api = siteBase(site), kind = classify(site);
    final ext = siteOptions(site);
    if (kind == SiteKind.paired) return _deviceFeed(site, req, scope);
    if (kind == SiteKind.rules) return _rules(site, req, scope);
    if (kind == SiteKind.alist) return _library(site, req, scope);
    if (kind == SiteKind.app) return _appFeed(site, req, scope);
    final rules = site['rules'];
    var base = api;
    J? body;
    if (kind == SiteKind.html && rules is J) {
      final template = str(rules[req.action]);
      base = req.ids.isNotEmpty
          ? req.ids
          : cmsUrl(template.isNotEmpty ? template : api, req.query);
    } else if (kind == SiteKind.cat) {
      base = appendEndpoint(api, req.action);
      body = {
        if (req.wd.isNotEmpty) 'wd': req.wd,
        if (req.ids.isNotEmpty) 'id': req.ids,
        if (req.t.isNotEmpty) 'tid': req.t,
        'page': req.pg,
        'pg': req.pg,
        'filter': true,
        'extend': {},
      };
    } else if (kind == SiteKind.remote) {
      base = cmsUrl(api, {
        if (req.action != 'home') 'ac': 'detail',
        if (req.action != 'home') 'pg': '${req.pg}',
        if (req.wd.isNotEmpty) 'wd': req.wd,
        if (req.t.isNotEmpty) 't': req.t,
        if (req.ids.isNotEmpty) 'ids': req.ids,
        if (req.action == 'home') 'filter': 'true',
        if (str(site['ext']).isNotEmpty)
          'extend': site['ext'] is String
              ? str(site['ext'])
              : jsonEncode(site['ext']),
        if (ext['query'] is J)
          for (final e in (ext['query'] as J).entries) e.key: str(e.value),
      });
    } else {
      base = cmsUrl(api, req.query);
    }
    if (!web(base)) throw const FormatException('无效的站点网址');
    final raw = await get(
      base,
      scope: scope,
      post: body,
      extra: siteHeaders(site, base),
      resolved: (url) => base = url,
    );
    scope?.check();
    final result = await _parseSitePage(
      raw,
      base,
      kind == SiteKind.html && rules is J ? rules : null,
      req.ids.isNotEmpty,
    );
    return (data: result, base: base, length: raw.length);
  }

  Future<FeedResult> _appFeed(
    J site,
    FeedRequest r,
    RequestScope? scope,
  ) async {
    final cfg = siteOptions(site);
    final api = siteBase(site);
    final defaults = {
      'home': 'index_video',
      'category': 'video',
      'search': 'search',
      'detail': 'video_detail',
    };
    final endpoint = str(cfg[r.action] ?? defaults[r.action]);
    final location = web(endpoint) ? endpoint : appendEndpoint(api, endpoint);
    var base = cmsUrl(location, {
      'limit': '30',
      'page': '${r.pg}',
      if (r.wd.isNotEmpty) 'text': r.wd,
      if (r.t.isNotEmpty) 'tid': r.t,
      if (r.ids.isNotEmpty) 'id': r.ids,
    });
    final raw = await get(
      base,
      scope: scope,
      extra: siteHeaders(site, base),
      resolved: (address) => base = address,
    );
    final json = jsonDecode(raw);
    final dynamic data = json is J ? json['data'] ?? json : json;
    final items = <J>[], cats = <J>[];
    if (r.action == 'detail' && data is J) {
      final full = data['vod_info'] is J ? data['vod_info'] as J : data;
      final groups = maps(full['vod_play_list'] ?? data['vod_url_with_player']);
      final rows = <J>[];
      for (final group in groups) {
        final list = maps(group['urls']);
        final p = group['player_info'];
        final name = str(
          group['name'] ??
              (p is J ? p['show'] ?? p['from'] : null) ??
              group['from'],
        );
        rows.add({
          'name': name,
          'value': list.isEmpty
              ? str(group['url'] ?? group['urls'])
              : list
                    .map((e) => '${str(e["name"])}\$${str(e["url"])}')
                    .join('#'),
        });
      }
      items.add({
        ...full,
        'vod_id': full['vod_id'] ?? r.ids,
        if (rows.isNotEmpty) ...{
          'vod_play_from': rows.map((e) => e['name']).join(r'$$$'),
          'vod_play_url': rows.map((e) => e['value']).join(r'$$$'),
        },
      });
    } else {
      final list = maps(data is J ? data['list'] ?? data['recommend'] : data);
      if (data is J) cats.addAll(maps(data['class'] ?? data['type_list']));
      for (final e in list) {
        if (e['vlist'] is List || e['list'] is List) {
          cats.add({
            'type_id': e['type_id'] ?? e['id'],
            'type_name': e['type_name'] ?? e['name'],
          });
          items.addAll(maps(e['vlist'] ?? e['list']));
        } else {
          items.add(e);
        }
      }
    }
    return (
      base: base,
      length: raw.length,
      data: {
        'list': items,
        'class': cats,
        'pagecount': data is J ? data['pagecount'] ?? data['totalpage'] : null,
      },
    );
  }
}

bool mediaFile(String name) => RegExp(
  r'\.(mp4|m4v|mkv|mov|avi|webm|m3u8|flv|ts|mpd|m2ts|wmv|mpg|mpeg|rmvb|mxf|asf|mp3|aac|m4a|flac|opus|ogg|wav)$',
  caseSensitive: false,
).hasMatch(name);

String libraryPath(String root, String value) {
  String path(String v) =>
      '/${v.replaceAll('\\', '/').split('/').where((s) => s.isNotEmpty && s != '.').join('/')}';
  final parent = path(root);
  final result = path(value.isEmpty ? parent : value);
  if (result.split('/').contains('..') ||
      result.contains('\x00') ||
      parent != '/' && parent != result && !result.startsWith('$parent/')) {
    throw const FormatException('超出媒体库目录');
  }
  return result;
}

extension PersonalLibrary on Box {
  Future<FeedResult> _library(
    J site,
    FeedRequest r,
    RequestScope? scope,
  ) async {
    final cfg = siteOptions(site), base = siteBase(site);
    final root = str(site['root'] ?? cfg['root'] ?? cfg['path']);
    final path = libraryPath(root, r.ids.isNotEmpty ? r.ids : r.t);
    final version = str(site['version'] ?? cfg['version']);
    final token = str(site['token'] ?? cfg['token']);
    final password = str(site['password'] ?? cfg['password']);
    final search = r.wd.isNotEmpty, file = r.ids.isNotEmpty;
    const perPage = 60;
    Future<FeedResult> read(bool legacy) async {
      final endpoint = legacy
          ? (search ? 'public/search' : 'public/path')
          : (search
                ? 'fs/search'
                : file
                ? 'fs/get'
                : 'fs/list');
      final api = appendEndpoint(
        base,
        Uri.parse(base).path.replaceFirst(RegExp(r'/+$'), '').endsWith('/api')
            ? endpoint
            : 'api/$endpoint',
      );
      final body = <String, dynamic>{
        if (!search || legacy) 'path': path,
        if (search) ...{
          'parent': path,
          'keywords': r.wd,
          if (legacy) 'keyword': r.wd,
        },
        'password': password,
        if (!file) ...{
          'page': r.pg,
          'per_page': perPage,
          if (legacy) ...{'page_num': r.pg, 'page_size': perPage},
        },
      };
      final raw = await get(
        api,
        extra: {
          ...siteHeaders(site, api),
          if (token.isNotEmpty) 'Authorization': token,
        },
        post: body,
        scope: scope,
      );
      final result = jsonDecode(raw);
      if (result is! J) throw const FormatException('媒体库返回格式错误');
      final code = str(result['code']);
      if (code.isNotEmpty && !['0', '200'].contains(code)) {
        if (code == '404') throw const HttpException('HTTP 404');
        if (['401', '403'].contains(code)) {
          throw const HttpException('HTTP 403');
        }
        throw const FormatException('媒体库请求失败，请检查目录、版本或权限');
      }
      final dynamic data = result['data'] ?? result;
      final entries = maps(
        data is J ? data['content'] ?? data['files'] ?? data['list'] : data,
      );
      final videos = <J>[];
      if (file) {
        final info = entries.isNotEmpty ? entries.first : data;
        if (info is! J) throw const FormatException('未找到该文件');
        final url = absolute(
          base,
          info['raw_url'] ?? info['url'] ?? info['download_url'],
        );
        if (!web(url)) throw const FormatException('暂无授权下载地址，请检查访问权限');
        videos.add({
          'vod_id': path,
          'vod_name': info['name'] ?? path.split('/').last,
          'vod_pic': info['thumb'] ?? info['thumbnail'],
          'vod_play_from': '媒体库',
          'vod_play_url': '正片\$$url',
          '_direct': url,
        });
      } else {
        for (final e in entries) {
          final name = str(e['name']);
          if (name.isEmpty ||
              name.contains('/') ||
              name.contains('\\') ||
              name == '..' ||
              name == '.') {
            continue;
          }
          final dir =
              e['is_dir'] == true ||
              e['is_dir'] == 1 ||
              legacy && str(e['type']) == '1' ||
              e['type'] == 'folder';
          if (!dir && !mediaFile(name)) continue;
          final parent = str(e['parent']).isEmpty ? path : str(e['parent']);
          final nested = libraryPath(root, '$parent/$name');
          videos.add({
            'vod_id': nested,
            'vod_name': name,
            'vod_pic': e['thumb'] ?? e['thumbnail'],
            'vod_remarks': dir ? '文件夹' : name.split('.').last.toUpperCase(),
            if (dir) 'folder': true,
          });
        }
      }
      final total = data is J ? int.tryParse(str(data['total'])) : null;
      final count = total == null
          ? r.pg + (entries.length >= perPage ? 1 : 0)
          : (total / perPage).ceil();
      return (
        base: base,
        length: raw.length,
        data: {'list': videos, 'pagecount': count < 1 ? 1 : count, 'class': []},
      );
    }

    if (version == '2' || version == 'v2') return read(true);
    try {
      return await read(false);
    } on HttpException catch (e) {
      if (!['', 'auto'].contains(version) || e.message != 'HTTP 404') rethrow;
      return read(true);
    }
  }
}
