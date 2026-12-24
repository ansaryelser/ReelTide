part of 'core.dart';

J decodeObject(String raw) {
  final value = jsonDecode(relaxedJson(raw.trim()));
  if (value is! J) throw const FormatException('需要 JSON 对象');
  return value;
}

extension Collections on Box {
  /// A repository list may reference ordinary subscriptions or nested lists.
  /// Never use paths supplied by remote documents to read local files.
  Future<J> subscription(
    String raw,
    String origin, {
    RequestScope? scope,
  }) async {
    final seen = <String>{origin};
    final failures = <String>[];
    Future<J> visit(String text, String path, int depth) async {
      scope?.check();
      final data = decodeObject(text);
      final children =
          data['urls'] ?? data['storeHouse'] ?? data['repositories'];
      if (children is! List || children.isEmpty) return parseConfig(text, path);
      if (depth >= 4) throw const FormatException('多仓嵌套过深');
      final sites = <J>[], parsers = <J>[], headers = <J>[], live = <J>[];
      final rows = <J>[];
      var index = 0;
      for (final entry in children) {
        if (seen.length > 32) throw const FormatException('单个订阅最多读取 32 个子地址');
        index++;
        final child = entry is String ? <String, dynamic>{'url': entry} : entry;
        if (child is! J || child['enabled'] == false) continue;
        final address = str(child['url'] ?? child['source']);
        if (address.isEmpty) continue;
        final resolved = web(address)
            ? address
            : web(path)
            ? absolute(path, address)
            : '';
        if (resolved.isEmpty) {
          failures.add('第 $index 个地址不是有效的网络订阅');
          continue;
        }
        if (!seen.add(resolved)) continue;
        try {
          final contents = await get(resolved, scope: scope, limit: 8000000);
          final sub = await visit(contents, resolved, depth + 1);
          final group = str(
            child['name'] ?? child['sourceName'] ?? sub['name'],
          );
          final tag = group.isEmpty ? '仓库 $index' : group;
          final keys = <String, String>{};
          for (final s in maps(sub['sites'])) {
            final key = '${sha256.convert(utf8.encode(resolved))}#${s['key']}';
            keys[str(s['key'])] = key;
            keys[str(s['name'])] = key;
            sites.add({
              ...s,
              'key': key,
              'group': s['group'] ?? tag,
              'collection': tag,
            });
          }
          final nested = sub['tvboxDesktop'];
          if (nested is J && nested['home'] is J) {
            for (final r in maps(nested['home']['sections'])) {
              final mapped = keys[str(r['site'])];
              if (mapped != null) rows.add({...r, 'site': mapped});
            }
          }
          parsers.addAll(maps(sub['parses']));
          live.addAll(maps(sub['lives']));
          headers.addAll(maps(sub['headers']));
        } catch (_) {
          scope?.check();
          failures.add('第 $index 个子订阅未能读取');
        }
      }
      if (sites.isEmpty && live.isEmpty && parsers.isEmpty) {
        throw const FormatException('没有可用的子订阅，请检查多仓地址');
      }
      return <String, dynamic>{
        'name': data['name'] ?? '多仓订阅',
        'sites': sites,
        'parses': parsers,
        'headers': headers,
        'lives': live,
        if (rows.isNotEmpty)
          'tvboxDesktop': {
            'home': {'sections': rows},
          },
        if (failures.isNotEmpty) 'warnings': failures,
      };
    }

    return visit(raw, origin, 0);
  }
}
