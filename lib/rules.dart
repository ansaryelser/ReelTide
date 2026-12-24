part of 'core.dart';

String? ruleProblem(J site) {
  final cfg = site['ext'] ?? site['ruleText'] ?? site['rules'];
  return cfg is J || cfg is String && (web(cfg) || cfg.trim().isNotEmpty)
      ? null
      : '请添加声明式规则或配置执行服务';
}

dynamic _path(dynamic object, String key) {
  dynamic v = object;
  for (final p
      in key
          .replaceFirst(RegExp(r'^json:|^\$\.?'), '')
          .replaceAll('[', '.')
          .replaceAll(']', '')
          .split('.')) {
    if (p.isEmpty) continue;
    if (v is J) {
      v = v[p];
    } else if (v is List) {
      final n = int.tryParse(p);
      if (n == null || n < 0) return null;
      v = v.elementAtOrNull(n);
    } else {
      return null;
    }
  }
  return v;
}

class _Fragments {
  final String? _source;
  final dom.Element? _node;
  late final dom.Document _document = html.parse(_source!);
  late final String raw = _source ?? _node!.outerHtml;
  dom.Element? get element => _node ?? _document.body?.children.firstOrNull;
  _Fragments(this._source) : _node = null;
  _Fragments.node(this._node) : _source = null;

  Iterable<dom.Element> find(String selector) {
    final node = _node;
    if (node == null) return _document.querySelectorAll(selector);
    if (selector == node.localName) return [node];
    return node.querySelectorAll(selector);
  }

  static bool delimited(String value) {
    final sep = value.indexOf('&&');
    if (sep < 0) return false;
    final left = value.substring(0, sep);
    return left.contains('<') ||
        left.contains('"') ||
        left.contains("'") ||
        left.endsWith('=') ||
        left.endsWith('>');
  }

  static List<String> chunks(String text, String rule, {bool include = false}) {
    final pair = rule.split('&&');
    if (pair.length != 2 || pair.first.isEmpty || pair.last.isEmpty) return [];
    final result = <String>[];
    int at = 0;
    while (at < text.length && result.length < 5000) {
      final first = text.indexOf(pair.first, at);
      if (first < 0) break;
      final end = text.indexOf(pair.last, first + pair.first.length);
      if (end < 0) break;
      result.add(
        text.substring(
          include ? first : first + pair.first.length,
          include ? end + pair.last.length : end,
        ),
      );
      at = end + pair.last.length;
      if (!include) break;
    }
    return result;
  }

  List<_Fragments> select(String pattern) {
    if (pattern.isEmpty || pattern == '*') return [this];
    if (delimited(pattern)) {
      return [
        for (final raw in chunks(raw, pattern, include: true)) _Fragments(raw),
      ];
    }
    final selector = pattern
        .replaceAll('&&', ' ')
        .replaceAll(RegExp(r':first(?![-\w])'), ':first-of-type');
    final position = RegExp(r':eq\((\d+)\)').firstMatch(selector);
    if (position != null) {
      final prefix = selector.substring(0, position.start).trim(),
          rest = selector.substring(position.end).trim();
      final match = find(prefix).elementAtOrNull(int.parse(position[1]!));
      if (match == null) return [];
      final group = _Fragments.node(match);
      return rest.isEmpty ? [group] : group.select(rest);
    }
    return find(selector).take(5000).map(_Fragments.node).toList();
  }

  String value(String rule, {String fallback = 'Text'}) {
    if (rule.isEmpty) return '';
    if (delimited(rule)) return chunks(raw, rule).firstOrNull?.trim() ?? '';
    final parts = rule.split('&&');
    const attrs = {
      'text',
      'html',
      'href',
      'src',
      'data-src',
      'data-original',
      'data-url',
      'alt',
      'title',
      'data-id',
      'value',
    };
    final attribute = attrs.contains(parts.last.toLowerCase())
        ? parts.removeLast()
        : fallback;
    final query = parts.join(' ');
    final el = query.isEmpty || query == '*'
        ? element
        : select(query).firstOrNull?.element;
    if (el == null) return '';
    return switch (attribute.toLowerCase()) {
      'text' => el.text.trim(),
      'html' => el.innerHtml,
      'src' => str(
        el.attributes['data-original'] ??
            el.attributes['data-src'] ??
            el.attributes['data-lazy-src'] ??
            el.attributes['src'],
      ),
      _ => str(el.attributes[attribute]),
    };
  }
}

extension ReadRules on RulePage {
  J read(String raw, FeedRequest req) {
    final f = fields;
    final json = f['json'] == true || str(f['list']).startsWith('json:');
    final doc = json ? null : _Fragments(raw);
    final root = json ? jsonDecode(raw) : null;
    String text(dynamic node, String k, {String fallback = 'Text'}) {
      final rule = str(f[k]);
      if (rule.isEmpty) return '';
      return node is _Fragments
          ? node.value(rule, fallback: fallback)
          : str(_path(node, rule));
    }

    String link(String path, String prefix) {
      if (path.isEmpty) return '';
      if (web(path)) return path;
      return absolute(url, prefix + path);
    }

    if (req.ids.isEmpty) {
      final list = str(f['list']);
      if (list.isEmpty) throw const FormatException('未配置列表字段');
      final dynamic items = json ? _path(root, list) : doc!.select(list);
      final results = <J>[];
      if (items is List) {
        for (final node in items.take(5000)) {
          final id = text(node, 'link', fallback: 'href');
          if (id.isEmpty) continue;
          results.add({
            'vod_id': json && !web(id) && f['prefix'] == ''
                ? id
                : link(id, f['prefix']),
            'vod_name': text(node, 'name'),
            'vod_pic': link(text(node, 'pic', fallback: 'src'), ''),
            'vod_remarks': text(node, 'remarks'),
          });
        }
      }
      return {
        'list': results,
        'class': categories,
        'pagecount': results.isEmpty ? req.pg : req.pg + 1,
      };
    }
    final names = <String>[], streams = <String>[];
    void collect(Iterable items, String label) {
      final episodes = <String>[];
      for (final item in items.take(5000)) {
        final address = link(
          text(item, 'playLink', fallback: 'href'),
          f['playPrefix'],
        );
        if (!web(address)) continue;
        var name = text(item, 'playName').replaceAll(RegExp(r'[$#]'), ' ');
        if (name.isEmpty) name = '第 ${episodes.length + 1} 集';
        episodes.add('$name\$$address');
      }
      if (episodes.isEmpty) return;
      names.add(label.isEmpty ? '线路 ${names.length + 1}' : label);
      streams.add(episodes.join('#'));
    }

    final list = str(f['playList']);
    final selector = str(f['playItem']);
    if (json) {
      final groups = _path(root, list);
      if (groups is List) {
        if (selector.isEmpty || selector == 'a' || selector == '*') {
          collect(groups, '');
        } else {
          for (final group in groups) {
            final items = _path(group, selector);
            if (items is List) collect(items, text(group, 'tabName'));
          }
        }
      }
    } else {
      final tabs = f['tabs'] == '' ? <_Fragments>[] : doc!.select(f['tabs']);
      String label(int i) => i >= tabs.length
          ? ''
          : tabs[i].value(f['tabName'] == '' ? 'Text' : f['tabName']);
      if (list.contains('#id')) {
        for (int i = 0; i < (tabs.isEmpty ? 1 : tabs.length); i++) {
          collect(doc!.select(list.replaceAll('#id', '$i')), label(i));
        }
      } else {
        final groups = doc!.select(list.isEmpty ? '.playlist' : list);
        if (groups.isNotEmpty &&
            groups.first.element?.localName == 'a' &&
            selector == 'a') {
          collect(groups, label(0));
        } else {
          for (final (i, group) in groups.indexed) {
            collect(group.select(selector), label(i));
          }
        }
      }
    }
    final name = text(doc ?? root, 'detailName');
    return {
      'list': [
        {
          'vod_id': req.ids,
          'vod_name': name.isNotEmpty ? name : (doc?.value('h1') ?? ''),
          'vod_content': text(doc ?? root, 'detailContent'),
          'vod_play_from': names.join(r'$$$'),
          'vod_play_url': streams.join(r'$$$'),
        },
      ],
    };
  }
}

// Keep only the page, text and value-type request in the isolate closure.
Future<J> _parseRulePage(RulePage page, String raw, FeedRequest req) async {
  if (raw.length < 32768) return page.read(raw, req);
  return Isolate.run(() => page.read(raw, req));
}

extension RuleAdapter on Box {
  Future<FeedResult> _rules(
    J site,
    FeedRequest req,
    RequestScope? scope,
  ) async {
    final ext = site['ext'] ?? site['ruleText'] ?? site['rules'];
    final J rule;
    if (ext is J) {
      rule = ext;
    } else if (web(str(ext))) {
      final url = str(ext);
      final raw = await get(url, scope: scope, limit: 2000000);
      rule = ruleData(raw);
    } else {
      rule = ruleData(str(ext));
    }
    final page = RulePage(rule, req, siteBase(site));
    if (req.categories && page.categories.isNotEmpty) {
      return (
        base: page.url,
        length: 0,
        data: {'list': [], 'class': page.categories},
      );
    }
    var base = page.url;
    final raw = await get(
      page.url,
      scope: scope,
      resolved: (address) => base = address,
      extra: {
        ...siteHeaders(site, page.url),
        if (web(page.home) &&
            Uri.parse(page.url).origin == Uri.parse(page.home).origin)
          ...page.headers,
      },
    );
    scope?.check();
    final resolved = base == page.url
        ? page
        : RulePage._(
            page.fields,
            base,
            page.home,
            page.categories,
            page.headers,
          );
    final data = await _parseRulePage(resolved, raw, req);
    return (base: base, length: raw.length, data: data);
  }
}
