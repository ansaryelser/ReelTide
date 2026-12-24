part of 'core.dart';

enum SearchRange {
  all('全部'),
  group('同组'),
  site('本站');

  final String label;
  const SearchRange(this.label);
}

String groupFor(J site) {
  final group = str(site['group'] ?? site['groupName']);
  return jsonEncode([site['source'], group]);
}

List<J> searchSites(Iterable<J> sites, SearchRange range, String anchor) {
  final options = sites.where((s) => !off(s['searchable'])).toList();
  if (range == SearchRange.all) return options;
  final ref = options.where((s) => s['uid'] == anchor).firstOrNull;
  if (ref == null) return [];
  if (range == SearchRange.site) return [ref];
  return options.where((s) => groupFor(s) == groupFor(ref)).toList();
}

final _spaces = RegExp(r'[\s·：:，,！!_\-]+');
String _term(String text) => text.trim().toLowerCase().replaceAll(_spaces, '');

class TitleIndex {
  final _aliases = <String, ({String full, String short})>{};
  void clear() => _aliases.clear();

  ({String full, String short}) _alias(String name) {
    final cached = _aliases[name];
    if (cached != null) return cached;
    if (_aliases.length >= 2400) _aliases.remove(_aliases.keys.first);
    return _aliases[name] = _spell(name);
  }

  static ({String full, String short}) _spell(String name) {
    final text = name.length > 96 ? name.substring(0, 96) : name;
    final parts = PinyinHelper.getPinyinE(
      text,
    ).toLowerCase().split(' ').where((s) => s.isNotEmpty).toList();
    return (
      full: _term(parts.join()),
      short: _term(parts.map((s) => s[0]).join()),
    );
  }

  bool matches(String title, String input) {
    final value = _term(input);
    if (value.isEmpty || _term(title).contains(value)) return true;
    if (!RegExp(r'^[a-z0-9]+$').hasMatch(value)) return false;
    final keys = _alias(title);
    return keys.full.contains(value) || keys.short.contains(value);
  }

  String expanded(String input, Iterable<String> terms) {
    final q = _term(input);
    if (q.length < 2 || !RegExp(r'^[a-z0-9]+$').hasMatch(q)) return input;
    String? only;
    for (final item in terms) {
      if (_term(item) == q) return input;
      final a = _alias(item);
      if (a.full == q || a.short == q) {
        if (only != null && only != item) return input;
        only = item;
      }
    }
    return only ?? input;
  }

  List<String> suggestions(String text, Iterable<String> terms) {
    final q = _term(text);
    if (q.isEmpty) return [];
    final latin = RegExp(r'^[a-z0-9]+$').hasMatch(q);
    final bins = List.generate(5, (_) => <String>{});
    for (final name in terms) {
      final raw = _term(name);
      if (raw.isEmpty) continue;
      if (raw == q) {
        bins[0].add(name);
      } else if (raw.startsWith(q)) {
        bins[1].add(name);
      } else if (raw.contains(q)) {
        bins[3].add(name);
      } else if (latin) {
        final a = _alias(name);
        if (a.full == q || a.short == q) {
          bins[0].add(name);
        } else if (a.full.startsWith(q) || a.short.startsWith(q)) {
          bins[2].add(name);
        } else if (a.full.contains(q) || a.short.contains(q)) {
          bins[4].add(name);
        }
      }
    }
    return bins.expand((b) => b).take(7).toList();
  }
}

final titleIndex = TitleIndex();

extension LocalSearch on Box {
  Iterable<String> titles({int limit = 800}) sync* {
    final seen = <String>{};
    for (final source in [
      maps(data['history']),
      maps(data['favorites']),
      for (final cached in _cache.values.toList().reversed)
        if (cached.expires.isAfter(DateTime.now())) maps(cached.value['list']),
    ]) {
      for (final item in source) {
        final name = title(item);
        if (name.isNotEmpty && seen.add(name)) yield name;
        if (seen.length >= limit) return;
      }
    }
  }
}
