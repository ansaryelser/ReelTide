part of 'main.dart';

typedef _Station = ({String group, String name, List<String> urls});

class Live extends StatefulWidget {
  const Live({super.key});
  @override
  State<Live> createState() => _Live();
}

class _Live extends State<Live> {
  Channels groups = {};
  List<_Station> all = [];
  final health = <String, bool>{};
  final search = TextEditingController();
  final gridScroll = ScrollController();
  String group = '', filter = '', error = '', checkingGroup = '';
  bool busy = false, checking = false, hideDead = false, onlyStars = false;
  int version = 0, checked = 0, count = 0;
  Timer? refreshTimer;
  Set<String> get stars => (box.data['channels'] is List
      ? (box.data['channels'] as List).whereType<String>().toSet()
      : <String>{});
  String stationId(_Station item) => jsonEncode([item.group, item.name]);
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    version++;
    refreshTimer?.cancel();
    search.dispose();
    gridScroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final run = ++version;
    final entries = [for (final s in box.active) ...maps(s['lives'])];
    final merged = <String, Map<String, List<String>>>{};
    final failures = <String>[];
    setState(() {
      busy = true;
      checking = false;
      checked = count = 0;
      error = '';
      health.clear();
    });
    final chunks = List<Channels?>.filled(entries.length, null);
    await batch(entries.indexed, (e) async {
      if (run != version || !mounted) return;
      try {
        chunks[e.$1] = await box.channels(e.$2);
      } catch (err) {
        failures.add('${e.$2["name"] ?? "直播源"} · ${friendly(err)}');
      }
    });
    if (!mounted || run != version) return;
    for (final chunk in chunks.whereType<Channels>()) {
      for (final g in chunk.entries) {
        final channels = merged[g.key] ??= {};
        for (final c in g.value.entries) {
          channels[c.key] = {...?channels[c.key], ...c.value}.toList();
        }
      }
    }
    setState(() {
      busy = false;
      error = failures.join('\n');
      if (merged.isNotEmpty || failures.isEmpty) {
        groups = merged;
        all = [
          for (final g in groups.entries)
            for (final c in g.value.entries)
              (group: g.key, name: c.key, urls: c.value),
        ];
      }
      if (!groups.containsKey(group)) group = groups.keys.firstOrNull ?? '';
    });
  }

  void cancel() {
    version++;
    refreshTimer?.cancel();
    setState(() => checking = false);
  }

  Future<void> check() async {
    final id = ++version;
    final urls = groups[group]!.values.expand((u) => u).toSet();
    setState(() {
      checking = true;
      checkingGroup = group;
      checked = 0;
      count = urls.length;
    });
    await batch(urls, (u) async {
      if (!mounted || id != version) return;
      bool ok;
      try {
        await box.get(u, probe: true);
        ok = true;
      } catch (_) {
        ok = false;
      }
      if (!mounted || id != version) return;
      health[u] = ok;
      checked++;
      if (refreshTimer?.isActive != true) {
        refreshTimer = Timer(const Duration(milliseconds: 200), () {
          if (mounted && id == version) setState(() {});
        });
      }
    });
    if (mounted && id == version) {
      refreshTimer?.cancel();
      setState(() => checking = false);
      final available = urls.where((u) => health[u] == true).length;
      toast('$checkingGroup · $available / $count 条线路有响应');
    }
  }

  void top() {
    if (gridScroll.hasClients) gridScroll.jumpTo(0);
  }

  void select(String key) {
    top();
    search.clear();
    setState(() {
      group = key;
      filter = '';
      onlyStars = false;
    });
  }

  void star(_Station item) {
    final id = stationId(item), set = stars;
    if (!set.add(id)) set.remove(id);
    setState(() {
      box.data['channels'] = set.toList();
      saveChanges();
    });
  }

  void play(_Station item) {
    final urls = item.urls;
    final preferred = urls.indexWhere((u) => health[u] == true);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Watch(
          channel: item.name,
          line: preferred < 0 ? 0 : preferred,
          lines: [
            for (final (i, u) in urls.indexed)
              (name: '线路 ${i + 1}', episodes: [(name: item.name, url: u)]),
          ],
        ),
      ),
    );
  }

  Widget groupButton(
    String name,
    int n,
    bool selected,
    VoidCallback action, {
    IconData? icon,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Material(
      color: selected ? pale : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: action,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: Colors.orange),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: label(
                  name,
                  color: selected ? blue : ink,
                  bold: selected,
                  max: 1,
                ),
              ),
              label(n, color: selected ? blue : grey, size: 12),
            ],
          ),
        ),
      ),
    ),
  );
  Widget station(_Station item, bool favorite) {
    final ok = item.urls.where((u) => health[u] == true).length;
    final dead = item.urls.every((u) => health[u] == false);
    final color = ok > 0
        ? const Color(0xff15945b)
        : dead
        ? Colors.red
        : const Color(0xffacb7c6);
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: edge),
      ),
      child: InkWell(
        onTap: () => play(item),
        borderRadius: BorderRadius.circular(10),
        hoverColor: pale,
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: item.name,
                      child: label(item.name, bold: true, max: 1, size: 14),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(Icons.circle, size: 8, color: color),
                        const SizedBox(width: 6),
                        Expanded(
                          child: label(
                            dead
                                ? '暂未响应'
                                : ok > 0
                                ? '$ok / ${item.urls.length} 条有响应'
                                : '${item.group} · ${item.urls.length} 线',
                            color: grey,
                            size: 12,
                            max: 1,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: favorite ? '取消频道收藏' : '收藏频道',
                onPressed: () => star(item),
                icon: Icon(
                  favorite ? Icons.star_rounded : Icons.star_border_rounded,
                  size: 19,
                  color: favorite ? Colors.orange : grey,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favorites = stars;
    final starred = all.where((e) => favorites.contains(stationId(e))).length;
    final visible = all.where((e) {
      if (onlyStars && !favorites.contains(stationId(e))) return false;
      if (filter.isEmpty && !onlyStars && e.group != group) return false;
      if (filter.isNotEmpty && !e.name.toLowerCase().contains(filter)) {
        return false;
      }
      return !hideDead || !e.urls.every((u) => health[u] == false);
    }).toList();
    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label('电视直播', bold: true, size: 23),
                    label(
                      '${groups.length} 个分组 · ${all.length} 个频道',
                      color: grey,
                      max: 1,
                    ),
                  ],
                ),
              ),
              if (checking)
                btn(
                  '停止检测  $checked / $count',
                  cancel,
                  icon: Icons.stop_circle_outlined,
                )
              else if (!onlyStars && filter.isEmpty && group.isNotEmpty)
                btn(
                  '检测本组线路',
                  busy ? null : check,
                  icon: Icons.monitor_heart_outlined,
                ),
              gap,
              IconButton(
                tooltip: '重新拉取',
                onPressed: busy || checking ? null : load,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          gap,
          if (checking || busy) ...[
            LinearProgressIndicator(
              value: checking && count > 0 ? checked / count : null,
              minHeight: 2,
            ),
            gap,
          ],
          if (error.isNotEmpty) ...[
            Tooltip(
              message: error,
              child: label(error, color: Colors.deepOrange, max: 1),
            ),
            gap,
          ],
          if (groups.isEmpty)
            Expanded(child: busy ? waiting() : empty('暂无直播频道，请检查订阅', load))
          else
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 160,
                    child: Column(
                      children: [
                        TextField(
                          controller: search,
                          style: const TextStyle(fontSize: 13),
                          decoration: InputDecoration(
                            hintText: '搜索频道',
                            prefixIcon: const Icon(Icons.search, size: 17),
                            suffixIcon: filter.isNotEmpty
                                ? IconButton(
                                    tooltip: '清空',
                                    onPressed: () {
                                      search.clear();
                                      top();
                                      setState(() => filter = '');
                                    },
                                    icon: const Icon(Icons.close, size: 15),
                                  )
                                : null,
                          ),
                          onChanged: (s) {
                            top();
                            setState(() => filter = s.trim().toLowerCase());
                          },
                        ),
                        gap,
                        Expanded(
                          child: ListView(
                            children: [
                              groupButton('我的频道', starred, onlyStars, () {
                                top();
                                search.clear();
                                setState(() {
                                  filter = '';
                                  onlyStars = true;
                                });
                              }, icon: Icons.star_rounded),
                              for (final g in groups.entries)
                                groupButton(
                                  g.key,
                                  g.value.length,
                                  !onlyStars &&
                                      filter.isEmpty &&
                                      group == g.key,
                                  () => select(g.key),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  gap,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: label(
                                '${filter.isNotEmpty
                                    ? "搜索结果"
                                    : onlyStars
                                    ? "我的频道"
                                    : group}  ·  ${visible.length}',
                                bold: true,
                                size: 16,
                                max: 1,
                              ),
                            ),
                            if (health.isNotEmpty)
                              FilterChip(
                                selected: hideDead,
                                label: const Text('隐藏无响应'),
                                onSelected: (v) => setState(() => hideDead = v),
                              ),
                          ],
                        ),
                        gap,
                        Expanded(
                          child: visible.isEmpty
                              ? empty(onlyStars ? '点击频道旁的星标即可收藏' : '没有匹配的频道')
                              : GridView.builder(
                                  controller: gridScroll,
                                  gridDelegate:
                                      const SliverGridDelegateWithMaxCrossAxisExtent(
                                        maxCrossAxisExtent: 210,
                                        mainAxisExtent: 76,
                                        crossAxisSpacing: 10,
                                        mainAxisSpacing: 10,
                                      ),
                                  itemCount: visible.length,
                                  itemBuilder: (_, i) => station(
                                    visible[i],
                                    favorites.contains(stationId(visible[i])),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
