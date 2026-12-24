part of 'core.dart';

/// A literal-only reader for pasted rule objects. There is intentionally no
/// evaluator, callback mechanism, string interpolation or native API access.
class _LiteralReader {
  final String text;
  int pos = 0;
  _LiteralReader(this.text);
  Never bad() =>
      throw FormatException('第 $pos 个字符附近不是声明式字段。包含可执行代码的规则需要单独的执行服务');
  String get now => pos < text.length ? text[pos] : '';
  void space() {
    while (pos < text.length) {
      if (text.startsWith('//', pos)) {
        final next = text.indexOf('\n', pos + 2);
        pos = next < 0 ? text.length : next + 1;
      } else if (text.startsWith('/*', pos)) {
        final next = text.indexOf('*/', pos + 2);
        if (next < 0) bad();
        pos = next + 2;
      } else if (now.trim().isEmpty) {
        pos++;
      } else {
        break;
      }
    }
  }

  bool accept(String c) {
    space();
    if (!text.startsWith(c, pos)) return false;
    pos += c.length;
    return true;
  }

  String string() {
    final quote = now;
    pos++;
    final out = StringBuffer();
    while (pos < text.length) {
      final c = text[pos++];
      if (c == quote) return out.toString();
      if (c != '\\') {
        out.write(c);
        continue;
      }
      if (pos >= text.length) bad();
      final next = text[pos++];
      if (next == 'u' || next == 'x') {
        final count = next == 'u' ? 4 : 2;
        if (pos + count > text.length) bad();
        final code = int.tryParse(text.substring(pos, pos + count), radix: 16);
        if (code == null) bad();
        out.writeCharCode(code);
        pos += count;
      } else {
        out.write(
          const {'n': '\n', 'r': '\r', 't': '\t', 'b': '\b', 'f': '\f'}[next] ??
              next,
        );
      }
    }
    bad();
  }

  String key() {
    space();
    if (now == '"' || now == "'") return string();
    final name = RegExp(r'[\w$\u3400-\u9fff]+').matchAsPrefix(text, pos);
    if (name == null) bad();
    pos = name.end;
    return name[0]!;
  }

  dynamic read(int depth) {
    if (depth >= 36) bad();
    space();
    if (now == '"' || now == "'") return string();
    if (accept('{')) {
      final result = <String, dynamic>{};
      while (!accept('}')) {
        final name = key();
        if (!accept(':')) bad();
        result[name] = read(depth + 1);
        if (!accept(',')) {
          if (!accept('}')) bad();
          break;
        }
      }
      return result;
    }
    if (accept('[')) {
      final result = <dynamic>[];
      while (!accept(']')) {
        result.add(read(depth + 1));
        if (!accept(',')) {
          if (!accept(']')) bad();
          break;
        }
      }
      return result;
    }
    if (accept('true')) return true;
    if (accept('false')) return false;
    if (accept('null')) return null;
    final numeric = RegExp(
      r'-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?',
    ).matchAsPrefix(text, pos);
    if (numeric != null) {
      pos = numeric.end;
      final value = num.tryParse(numeric[0]!);
      if (value == null || !value.isFinite) bad();
      return value;
    }
    bad();
  }

  J parse() {
    space();
    final prefix = RegExp(
      r'(?:(?:var|let|const)\s+)?rule\s*=\s*|export\s+default\s+',
    ).matchAsPrefix(text, pos);
    if (prefix != null) pos = prefix.end;
    final result = read(0);
    accept(';');
    space();
    if (result is! J || pos != text.length) bad();
    return result;
  }
}

J ruleData(String input) {
  if (input.length > 2000000) throw const FormatException('规则超过 2 MB');
  return _LiteralReader(input.trim()).parse();
}

String _ruleValue(J rule, List<String> names, [String fallback = '']) {
  for (final name in names) {
    final value = rule[name];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return fallback;
}

String _interpolate(String template, FeedRequest req) {
  final raw = template.split(';').first;
  var value = raw;
  final first = RegExp(r'\[([^\[\]]*)\]').firstMatch(value);
  if (first != null) {
    value = req.pg == 1 ? first[1]! : value.replaceFirst(first[0]!, '');
  }
  for (final item in {
    '{wd}': req.wd,
    '{keyword}': req.wd,
    '{searchword}': req.wd,
    '**': req.wd,
    '{pg}': '${req.pg}',
    '{page}': '${req.pg}',
    'fypage': '${req.pg}',
    'fyclass': req.t,
    '{cateId}': req.t,
    '{class}': req.t,
    '{t}': req.t,
    '{id}': req.ids,
    '{ids}': req.ids,
  }.entries) {
    value = value.replaceAll(item.key, Uri.encodeComponent(item.value));
  }
  return value;
}

class RulePage {
  final J fields;
  final String url, home;
  final List<J> categories;
  final Map<String, String> headers;
  RulePage._(this.fields, this.url, this.home, this.categories, this.headers);
  factory RulePage(J rule, FeedRequest req, String base) {
    final home = _ruleValue(rule, [
      'host',
      '主页url',
      '首页网址',
      '首页链接',
      '网站地址',
      'base',
    ], base);
    final from = req.action;
    String pick(List<String> names, [String fallback = '']) =>
        _ruleValue(rule, names, fallback);
    final template = switch (from) {
      'detail' =>
        web(req.ids)
            ? req.ids
            : pick(['detailUrl', 'detail', '详情链接', '详情url'], '{id}'),
      'search' => pick(['searchUrl', '搜索url', '搜索链接', '搜索地址', 'search']),
      'category' => pick(['url', '分类url', '分类链接', 'category']),
      _ => pick(['homeUrl', '首页推荐链接', '主页url', 'home'], home),
    };
    if (template.isEmpty) {
      throw FormatException(from == 'search' ? '本站未配置搜索' : '未配置分类链接');
    }
    final url = from == 'detail' && web(req.ids)
        ? req.ids
        : absolute(home, _interpolate(template, req));
    if (!web(url)) throw const FormatException('规则未给出有效网址');
    final cats = <J>[];
    final names = pick(['class_name', '分类名称']).split('&');
    final codes = pick(['class_url', '分类名称替换词']).split('&');
    for (int i = 0; i < names.length && i < codes.length; i++) {
      if (names[i].isNotEmpty && codes[i].isNotEmpty) {
        cats.add({'type_id': codes[i], 'type_name': names[i]});
      }
    }
    for (final item in pick(['分类']).split('&')) {
      if (item.contains(r'$')) {
        cats.add({
          'type_name': item.split(r'$').first,
          'type_id': item.split(r'$').last,
        });
      }
    }
    final labels = from == 'search'
        ? ['搜索', '分类']
        : from == 'home'
        ? ['首页推荐', '分类']
        : ['分类'];
    String field(List<String> keys, [String fallback = '']) => pick([
      for (final head in labels)
        for (final key in keys) '$head$key',
      ...keys,
    ], fallback);
    final first = pick(
      from == 'search'
          ? ['搜索']
          : from == 'home'
          ? ['推荐']
          : ['一级'],
    );
    final parts = (first.isEmpty || first == '*' ? pick(['一级']) : first).split(
      ';',
    );
    final details = rule['二级'] is J ? rule['二级'] as J : <String, dynamic>{};
    final result = <String, dynamic>{
      'list': field(['列表数组规则', '数组', 'list'], parts.elementAtOrNull(0) ?? ''),
      'name': field([
        '片单标题',
        '标题',
        'name',
      ], parts.elementAtOrNull(1) ?? 'a&&Text'),
      'pic': field([
        '片单图片',
        '图片',
        'pic',
      ], parts.elementAtOrNull(2) ?? 'img&&src'),
      'remarks': field([
        '片单副标题',
        '副标题',
        'remarks',
      ], parts.elementAtOrNull(3) ?? '.note&&Text'),
      'link': field([
        '片单链接',
        '链接',
        'link',
      ], parts.elementAtOrNull(4) ?? 'a&&href'),
      'prefix': field(['片单链接加前缀', '链接前缀']),
      'detailName': pick([
        '详情标题',
        '详情片名',
        'detailName',
      ], str(details['title']).split(';').first),
      'detailContent': pick([
        '简介',
        '简介内容',
        '剧情简介',
        'detailContent',
      ], str(details['content'])),
      'tabs': pick([
        '线路数组',
        '播放线路列表数组规则',
        '选集线路列表数组规则',
        'tabs',
      ], str(details['tabs'])),
      'tabName': pick(['线路标题', '播放线路标题', 'tabName']),
      'playList': pick(['播放数组', '选集列表数组规则', 'playList'], str(details['lists'])),
      'playItem': pick(['播放列表', '选集数组规则', 'playItem'], 'a'),
      'playLink': pick(['播放链接', '选集链接', 'playLink'], 'href'),
      'playName': pick(['播放标题', '选集标题', 'playName'], 'Text'),
      'playPrefix': pick(['播放链接前缀', '选集链接加前缀', 'playPrefix']),
      'json':
          rule['json'] == true || pick(['格式', 'type']).toLowerCase() == 'json',
    };
    if (result.values.any(
      (v) => v is String && v.toLowerCase().startsWith('js:'),
    )) {
      throw const FormatException('规则包含动态处理逻辑，需要执行服务');
    }
    return RulePage._(
      result,
      url,
      home,
      cats,
      requestHeaders(rule['headers'] ?? rule['header']),
    );
  }
}
