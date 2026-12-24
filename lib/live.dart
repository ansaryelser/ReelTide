part of 'main.dart';

class Live extends StatefulWidget {
  const Live({super.key});
  @override
  State<Live> createState() => _Live();
}

class _Live extends State<Live> {
  Map<String, List<Broadcast>> groups = {};
  LiveDirectory directory = LiveDirectory();
  List<Broadcast> all = [];
  final health = <String, bool>{}, latency = <String, int>{};
  final previews = <String, Uint8List>{};
  RequestScope? loading, checkingRun;
  final search = TextEditingController();
  final gridScroll = ScrollController();
  String group = '', filter = '', error = '', checkingGroup = '';
  bool busy = false,
      checking = false,
      hideDead = false,
      onlyStars = false,
      images = false;
  int version = 0, checked = 0, count = 0;
  Timer? refreshTimer, guideTimer;
  Set<String> get stars => (box.data['channels'] is List
      ? (box.data['channels'] as List).whereType<String>().toSet()
      : <String>{});
  String stationId(Broadcast item) => item.key;
  @override
  void initState() {
    super.initState();
    guideTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && directory.hasGuide) setState(() {});
    });
    load();
  }

  @override
  void dispose() {
    version++;
    refreshTimer?.cancel();
    guideTimer?.cancel();
    loading?.cancel();
    checkingRun?.cancel();
    search.dispose();
    gridScroll.dispose();
    super.dispose();
  }

  Future<void> manage() async {
    final before = jsonEncode(box.data['liveLists']);
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _LiveImport(),
    );
    if (!mounted || before == jsonEncode(box.data['liveLists'])) return;
    await load();
  }

  Future<void> load() async {
    loading?.cancel();
    checkingRun?.cancel();
    final scope = loading = RequestScope();
    final run = ++version;
    final lists = maps(box.data['liveLists']);
    final entries = [...lists, for (final s in box.active) ...maps(s['lives'])];
    var merged = LiveDirectory();
    final failures = <String>[];
    setState(() {
      busy = true;
      checking = false;
      checked = count = 0;
      error = '';
      health.clear();
      latency.clear();
      previews.clear();
    });
    final chunks = List<LiveDirectory?>.filled(entries.length, null);
    await batch(entries.indexed, (e) async {
      if (scope.cancelled || !mounted) return;
      try {
        chunks[e.$1] = await box.broadcast(
          e.$2,
          scope: scope,
          userFile: e.$1 < lists.length,
        );
      } catch (err) {
        failures.add('${e.$2["name"] ?? "直播源"} · ${friendly(err)}');
      }
    });
    if (!mounted || run != version) return;
    for (final chunk in chunks.whereType<LiveDirectory>()) {
      if (merged.stations.isEmpty) {
        merged = chunk;
      } else {
        merged.merge(chunk);
      }
    }
    setState(() {
      busy = false;
      error = failures.join('\n');
      directory = merged;
      groups = merged.byGroup;
      all = merged.stations.values.toList();
      if (!groups.containsKey(group)) group = groups.keys.firstOrNull ?? '';
    });
    final schedules = merged.feeds.where((f) => !f.perStation);
    await batch(schedules, (feed) async {
      if (!mounted || scope.cancelled) return;
      try {
        final parsed = await _readGuide(
          feed.url(),
          scope,
          local: feed.local,
          headers: feed.headers,
        );
        if (mounted && !scope.cancelled) {
          setState(() => feed.guide.merge(parsed));
        }
      } catch (_) {
        if (mounted && !scope.cancelled && !merged.hasGuide) {
          setState(() => error = [...failures, '部分节目单未能加载，直播仍可使用'].join('\n'));
        }
      }
    });
  }

  void cancel() {
    version++;
    checkingRun?.cancel();
    refreshTimer?.cancel();
    setState(() => checking = false);
  }

  Future<void> check() async {
    if (checking || group.isEmpty) return;
    final id = ++version;
    final scope = checkingRun = RequestScope();
    final entries = <String, Broadcast>{
      for (final b in groups[group] ?? const <Broadcast>[])
        for (final u in b.urls) u: b,
    };
    setState(() {
      checking = true;
      checkingGroup = group;
      checked = 0;
      count = entries.length;
    });
    bool active() => mounted && id == version && !scope.cancelled;
    await batch(entries.entries, (e) async {
      if (!active()) return;
      final u = e.key;
      try {
        final sample = await box.probeMedia((
          url: u,
          headers: e.value.headers[u] ?? {},
        ), scope: scope);
        if (!active()) return;
        health[u] = true;
        latency[u] = sample.elapsed;
      } catch (_) {
        if (!active()) return;
        health[u] = false;
        latency.remove(u);
      }
      checked++;
      if (refreshTimer?.isActive != true) {
        refreshTimer = Timer(const Duration(milliseconds: 180), () {
          if (active()) setState(() {});
        });
      }
    });
    if (!active()) return;
    refreshTimer?.cancel();
    setState(() => checking = false);
    final available = entries.keys.where((u) => health[u] == true).length;
    toast('$checkingGroup · $available / $count 条线路有媒体响应');
  }

  Future<void> preview() async {
    if (checking || group.isEmpty) return;
    final id = ++version;
    final scope = checkingRun = RequestScope();
    final sample = (groups[group] ?? const <Broadcast>[]).take(18);
    setState(() {
      images = true;
      checking = true;
      checked = 0;
      count = sample.length;
      previews.clear();
    });
    for (final item in sample) {
      if (!mounted || id != version) return;
      final u = item.urls[item.preferred(latency, health)];
      try {
        final frame = await decodeProbe(
          (url: u, headers: {...box.headers(u), ...?item.headers[u]}),
          scope: scope,
          preview: true,
          limit: const Duration(seconds: 6),
        );
        if (!mounted || id != version) return;
        if (frame.preview != null && frame.preview!.length < 1800000) {
          previews[item.key] = frame.preview!;
        }
      } catch (_) {
        /* A failed preview does not invalidate a previously responsive stream. */
      }
      if (mounted && id == version) setState(() => checked++);
    }
    if (mounted && id == version) {
      setState(() => checking = false);
      toast('已取得 ${previews.length} / $count 个频道的画面');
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

  void star(Broadcast item) {
    final id = stationId(item), set = stars;
    if (!set.add(id)) set.remove(id);
    setState(() {
      box.data['channels'] = set.toList();
      saveChanges();
    });
  }

  void play(Broadcast item) {
    if (checking) cancel();
    final tuner = LiveTuner(all, item, directory, latency, health);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Watch(
          channel: item.name,
          line: item.preferred(latency, health),
          lines: item.lines,
          tuner: tuner,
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
  Widget station(Broadcast item, bool favorite) {
    final current = item.upcoming();
    final preview = previews[item.key];
    final fastest = latency[item.urls[item.preferred(latency, health)]];
    final ok = item.urls.where((u) => health[u] == true).length;
    final dead = item.urls.every((u) => health[u] == false);
    final color = ok > 0
        ? const Color(0xff15945b)
        : dead
        ? Colors.red
        : const Color(0xffacb7c6);
    return Material(
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: edge),
      ),
      child: InkWell(
        onTap: () => play(item),
        borderRadius: BorderRadius.circular(10),
        hoverColor: pale,
        child: Column(
          children: [
            if (images)
              SizedBox(
                height: 102,
                width: double.infinity,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(10),
                  ),
                  child: ColoredBox(
                    color: subtle,
                    child: preview != null
                        ? Image.memory(
                            preview,
                            fit: BoxFit.cover,
                            cacheWidth: 360,
                          )
                        : web(item.logo)
                        ? Image.network(
                            item.logo,
                            headers: {
                              ...box.headers(item.logo),
                              ...item.headersFor(item.logo),
                            },
                            cacheWidth: 225,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                Icon(Icons.live_tv_outlined, color: grey),
                          )
                        : Icon(Icons.live_tv_outlined, color: grey),
                  ),
                ),
              ),
            Expanded(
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
                            child: label(
                              item.name,
                              bold: true,
                              max: 1,
                              size: 14,
                            ),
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
                                      ? '$ok / ${item.urls.length} 线 · ${fastest ?? 0} ms'
                                      : '${item.group} · ${item.urls.length} 线',
                                  color: grey,
                                  size: 12,
                                  max: 1,
                                ),
                              ),
                            ],
                          ),
                          if (current.now != null)
                            label(
                              current.now!.title,
                              max: 1,
                              size: 12,
                              color: blue,
                            ),
                          if (current.next != null)
                            label(
                              '${timeOf(current.next!.start)} · ${current.next!.title}',
                              max: 1,
                              size: 11,
                              color: grey,
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: favorite ? '取消频道收藏' : '收藏频道',
                      onPressed: () => star(item),
                      icon: Icon(
                        favorite
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 19,
                        color: favorite ? Colors.orange : grey,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favorites = stars;
    final starred = favorites.where(directory.stations.containsKey).length;
    final candidates = filter.isNotEmpty
        ? directory.search(filter)
        : onlyStars
        ? favorites.map((id) => directory.stations[id]).whereType<Broadcast>()
        : groups[group] ?? const <Broadcast>[];
    final visible = !hideDead && !onlyStars && candidates is List<Broadcast>
        ? candidates
        : candidates.where((e) {
            if (onlyStars && !favorites.contains(stationId(e))) return false;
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
              IconButton(
                tooltip: '管理直播列表',
                onPressed: busy || checking ? null : manage,
                icon: const Icon(Icons.playlist_add_rounded),
              ),
              if (!checking && group.isNotEmpty && !onlyStars && filter.isEmpty)
                PopupMenuButton<String>(
                  tooltip: '频道预览',
                  icon: const Icon(Icons.image_outlined),
                  onSelected: (v) {
                    if (v == 'preview') {
                      preview();
                    } else {
                      setState(() => images = !images);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'toggle',
                      child: Text(images ? '隐藏预览' : '显示台标与预览'),
                    ),
                    const PopupMenuItem(
                      value: 'preview',
                      child: Text('静音截取本组前 18 个频道的画面'),
                    ),
                  ],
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
            Expanded(
              child: busy
                  ? waiting()
                  : Center(
                      child: btn(
                        '添加直播列表',
                        manage,
                        primary: true,
                        icon: Icons.add,
                      ),
                    ),
            )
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
                                      SliverGridDelegateWithMaxCrossAxisExtent(
                                        maxCrossAxisExtent: images ? 260 : 222,
                                        mainAxisExtent:
                                            (images ? 102.0 : 0) +
                                            (!directory.hasGuide ? 76 : 104),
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
