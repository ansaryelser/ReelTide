part of 'core.dart';

J decodeObject(String raw) {
  dynamic value;
  try {
    value = jsonDecode(raw);
  } on FormatException {
    value = jsonDecode(relaxedJson(raw.trim()));
  }
  if (value is! J) throw const FormatException('需要 JSON 对象');
  return value;
}

typedef _SourcePage = ({J contents, List<dynamic> children});

Future<_SourcePage> _decodePage(String raw, String base) async {
  _SourcePage read() {
    final data = decodeObject(raw);
    final children = data['urls'] ?? data['storeHouse'] ?? data['repositories'];
    if (children is List && children.isNotEmpty) {
      return (contents: data, children: children);
    }
    return (contents: _configData(data, base), children: const <dynamic>[]);
  }

  if (raw.length < 65536) return read();
  return Isolate.run(read);
}

J _sourceEntry(J obj, String path, J prev, {String? alias}) => {
  ...obj,
  'path': path,
  'alias': alias ?? prev['alias'],
  'enabled': prev['enabled'] ?? true,
  'updated': DateTime.now().toString().substring(0, 16),
};

typedef _ChildSource = ({String url, J entry, int index});

extension Collections on Box {
  Future<J> _readSubscription(
    String path,
    RequestScope? scope,
    int width,
  ) async {
    scope?.check();
    var base = path;
    final txt = path == bundled
        ? await rootBundle.loadString('assets/public-sources.json')
        : web(path)
        ? await get(path, scope: scope, resolved: (actual) => base = actual)
        : await File(path).readAsString();
    return subscription(txt, base, scope: scope, concurrency: width);
  }

  /// Keep the original entries until the complete refresh is ready. A manual
  /// edit made while a source is in flight always wins over the older request.
  Future<List<String>> syncAll(RequestScope scope) async {
    scope.check();
    final snapshot = active;
    if (snapshot.isEmpty) return [];
    final width = snapshot.length.clamp(1, parallel);
    final perSource = (parallel ~/ width).clamp(1, 4);
    final updates = <J, J>{};
    final failures = <String>[];
    final iterator = snapshot.iterator;
    Future<void> worker() async {
      while (!scope.cancelled && iterator.moveNext()) {
        final old = iterator.current;
        final path = str(old['path']);
        try {
          final entry = await _readSubscription(path, scope, perSource);
          scope.check();
          updates[old] = _sourceEntry(entry, path, old);
        } catch (e) {
          scope.check();
          failures.add(
            '${old['alias'] ?? old['name'] ?? "订阅"} · ${friendly(e)}',
          );
        }
      }
    }

    await Future.wait(List.generate(width, (_) => worker()));
    scope.check();
    final list = sources;
    var changed = false;
    for (var i = 0; i < list.length; i++) {
      final update = updates[list[i]];
      if (update != null) {
        list[i] = update;
        changed = true;
      }
    }
    if (changed) _replaceSources(list);
    return failures;
  }

  /// Child links are always network addresses. Grouped reads overlap latency,
  /// then process the results in source order to keep the UI deterministic.
  Future<J> subscription(
    String raw,
    String origin, {
    RequestScope? scope,
    int? concurrency,
  }) async {
    final seen = <String>{origin};
    final width = (concurrency ?? parallel).clamp(1, 4);
    Future<J> visit(String text, String path, int depth) async {
      scope?.check();
      final document = await _decodePage(text, path);
      scope?.check();
      final data = document.contents, children = document.children;
      if (children.isEmpty) return data;
      if (depth >= 4) throw const FormatException('多仓嵌套过深');
      final sites = <J>[], parsers = <J>[], headers = <J>[], live = <J>[];
      final failures = <String>[];
      final rows = <J>[];
      if ([
        'sites',
        'lives',
        'parses',
      ].any((k) => data[k] is List && (data[k] as List).isNotEmpty)) {
        try {
          final own = _configData(data, path);
          sites.addAll(maps(own['sites']));
          live.addAll(maps(own['lives']));
          parsers.addAll(maps(own['parses']));
          headers.addAll(maps(own['headers']));
          if (own['warnings'] is List) {
            failures.addAll((own['warnings'] as List).whereType<String>());
          }
          final cfg = own['tvboxDesktop'];
          if (cfg is J && cfg['home'] is J) {
            rows.addAll(maps(cfg['home']['sections']));
          }
        } on FormatException {
          failures.add('主订阅的独立配置不可用');
        }
      }
      final jobs = <_ChildSource>[];
      for (final (offset, entry) in children.indexed) {
        final index = offset + 1;
        final child = entry is String ? <String, dynamic>{'url': entry} : entry;
        if (child is J && off(child['enabled'])) continue;
        final address = child is J ? str(child['url'] ?? child['source']) : '';
        if (child is! J || address.isEmpty) {
          failures.add('第 $index 个子订阅缺少地址');
          continue;
        }
        final resolved = web(address)
            ? address
            : web(path)
            ? absolute(path, address)
            : '';
        if (!web(resolved)) {
          failures.add('第 $index 个地址不是有效的网络订阅');
          continue;
        }
        if (!seen.add(resolved)) continue;
        if (seen.length > 33) throw const FormatException('单个订阅最多读取 32 个子地址');
        jobs.add((url: resolved, entry: child, index: index));
      }

      Future<({String raw, String base})?> fetchChild(_ChildSource job) async {
        try {
          var base = job.url;
          final contents = await get(
            job.url,
            scope: scope,
            limit: 8000000,
            resolved: (url) => base = url,
          );
          return (raw: contents, base: base);
        } catch (_) {
          scope?.check();
          return null;
        }
      }

      for (int offset = 0; offset < jobs.length; offset += width) {
        scope?.check();
        final batch = jobs.skip(offset).take(width).toList();
        final pages = await Future.wait(batch.map(fetchChild));
        for (final (i, job) in batch.indexed) {
          scope?.check();
          final page = pages[i];
          final index = job.index;
          if (page == null) {
            failures.add('第 $index 个子订阅未能读取');
            continue;
          }
          try {
            final sub = await visit(page.raw, page.base, depth + 1);
            final group = str(
              job.entry['name'] ?? job.entry['sourceName'] ?? sub['name'],
            );
            final tag = group.isEmpty ? '仓库 $index' : group;
            final keys = <String, String>{};
            final baseKey = sha256.convert(utf8.encode(job.url));
            String partition(J item) => '$baseKey/${str(item['_bundleId'])}';
            for (final s in maps(sub['sites'])) {
              final key = '$baseKey#${s['key']}';
              keys[str(s['key'])] = key;
              keys[str(s['name'])] = key;
              sites.add({
                ...s,
                'key': key,
                'group': s['group'] ?? tag,
                'collection': tag,
                '_bundleId': partition(s),
              });
            }
            final nested = sub['tvboxDesktop'];
            if (nested is J && nested['home'] is J) {
              for (final r in maps(nested['home']['sections'])) {
                final mapped = keys[str(r['site'])];
                if (mapped != null) rows.add({...r, 'site': mapped});
              }
            }
            for (final p in maps(sub['parses'])) {
              parsers.add({...p, '_bundleId': partition(p)});
            }
            live.addAll(maps(sub['lives']));
            headers.addAll(maps(sub['headers']));
            if (sub['warnings'] is List) {
              for (final reason
                  in (sub['warnings'] as List).whereType<String>()) {
                failures.add('第 $index 个子订阅 · $reason');
              }
            }
          } catch (_) {
            scope?.check();
            failures.add('第 $index 个子订阅未能读取');
          }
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
