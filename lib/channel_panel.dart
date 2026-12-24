part of 'main.dart';

Future<ProgrammeGuide> _readGuide(
  String path,
  RequestScope scope, {
  bool local = false,
  Map<String, String> headers = const {},
  String channel = '',
}) async {
  final String raw;
  if (web(path)) {
    raw = await box.get(
      path,
      extra: headers,
      gzipFile: Uri.parse(path).path.toLowerCase().endsWith('.gz'),
      scope: scope,
      limit: 48000000,
    );
  } else if (local && File(path).isAbsolute) {
    final file = File(path);
    final data = BytesBuilder(copy: false);
    final stream = path.toLowerCase().endsWith('.gz')
        ? gzip.decoder.bind(file.openRead())
        : file.openRead();
    await for (final chunk in stream) {
      scope.check();
      data.add(chunk);
      if (data.length > 48000000) throw const FormatException('节目单超过 48 MB');
    }
    raw = utf8.decode(data.takeBytes(), allowMalformed: true);
  } else {
    throw const FormatException('节目单地址无效');
  }
  scope.check();
  final result = raw.length > 90000
      ? await compute(_guideFromText, (raw, channel))
      : parseGuide(raw, fallbackChannel: channel);
  scope.check();
  return result;
}

ProgrammeGuide _guideFromText((String, String) data) =>
    parseGuide(data.$1, fallbackChannel: data.$2);

class LiveTuner {
  final List<Broadcast> channels;
  final LiveDirectory directory;
  final Map<String, int> latency;
  final Map<String, bool> health;
  Broadcast current;
  Programme? replay;
  LiveTuner(
    this.channels,
    this.current,
    this.directory,
    this.latency,
    this.health,
  );
  String get name =>
      replay == null ? current.name : '回看 · ${current.name} · ${replay!.title}';
  Broadcast adjacent(int delta) =>
      channels[(channels.indexOf(current) + delta) % channels.length];
  ({int index, List<Line> lines})? tune(
    Broadcast item, {
    Programme? programme,
  }) {
    String? url;
    if (programme != null) {
      url = replayUrl(item.replay, programme, days: item.days);
      if (url == null) return null;
    }
    current = item;
    replay = programme;
    if (url != null) {
      return (
        index: 0,
        lines: [
          (name: '回看', episodes: [(name: programme!.title, url: url)]),
        ],
      );
    }
    return (index: item.preferred(latency, health), lines: item.lines);
  }
}

class _ChannelPanel extends StatefulWidget {
  final _Watch state;
  final VoidCallback selected;
  const _ChannelPanel(this.state, this.selected);
  @override
  State<_ChannelPanel> createState() => _ChannelPanelState();
}

class _ChannelPanelState extends State<_ChannelPanel> {
  LiveTuner get unit => widget.state.tuner!;
  Broadcast get current => unit.current;
  Timer? timer;
  RequestScope? request;
  late String previous = current.key;
  late String group = current.group;
  String filter = '';
  bool showSchedule = false, loading = false;
  String notice = '';
  final field = TextEditingController();
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted) return;
      if (!loading &&
          current.listings.any((l) => l.needsLoad(DateTime.now()))) {
        pull();
      }
      setState(() {});
    });
    pull();
  }

  @override
  void didUpdateWidget(covariant _ChannelPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (previous != current.key) {
      previous = current.key;
      group = current.group;
      pull();
    }
  }

  void pull() async {
    request?.cancel();
    final scope = request = RequestScope();
    notice = '';
    loading = false;
    final now = DateTime.now();
    final pending = current.listings.where((l) => l.needsLoad(now));
    if (pending.isEmpty) return;
    loading = true;
    for (final item in pending) {
      try {
        final data = await _readGuide(
          item.url(now),
          scope,
          headers: item.feed.headers,
          channel: item.id.isEmpty ? item.name : item.id,
        );
        if (!mounted || scope.cancelled) return;
        item.feed.guide.merge(data);
        item.loaded = now;
      } catch (_) {
        if (!mounted || scope.cancelled) return;
        notice = '节目单加载失败，仍可收看直播';
      }
    }
    if (mounted && !scope.cancelled) setState(() => loading = false);
  }

  @override
  void dispose() {
    timer?.cancel();
    request?.cancel();
    field.dispose();
    scroll.dispose();
    super.dispose();
  }

  void choose(Broadcast item, {Programme? replay}) {
    widget.state.tune(item, programme: replay);
    widget.selected();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final picks = current.upcoming(now);
    final groups = unit.channels.map((e) => e.group).toSet();
    final available = unit.channels
        .where(
          (item) => filter.isEmpty
              ? item.group == group
              : titleIndex.matches(item.name, filter),
        )
        .toList();
    final programmes = current.programmes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label(current.name, bold: true, size: 16, max: 1),
              const SizedBox(height: 4),
              label(
                picks.now == null ? '暂无当前节目' : '正在播 · ${picks.now!.title}',
                color: blue,
                max: 2,
              ),
              if (picks.next != null)
                label(
                  '接下来 · ${timeOf(picks.next!.start)}  ${picks.next!.title}',
                  max: 1,
                  color: grey,
                  size: 12,
                ),
              if (loading) const LinearProgressIndicator(minHeight: 2),
              if (notice.isNotEmpty) label(notice, color: grey, size: 12),
              if (unit.replay != null)
                btn('回到直播', () => choose(current), primary: true),
              const SizedBox(height: 8),
              flow([
                tab(
                  '换台',
                  !showSchedule,
                  () => setState(() => showSchedule = false),
                ),
                tab('节目单', showSchedule, () {
                  setState(() => showSchedule = true);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || !scroll.hasClients) return;
                    final i = programmes.indexWhere((e) => e.end.isAfter(now));
                    scroll.jumpTo(
                      (i * 59.0).clamp(0, scroll.position.maxScrollExtent),
                    );
                  });
                }),
              ]),
            ],
          ),
        ),
        if (showSchedule)
          Expanded(
            child: programmes.isEmpty
                ? empty(loading ? '正在获取节目单' : '此频道暂无节目单')
                : ListView.builder(
                    controller: scroll,
                    itemExtent: 59,
                    itemCount: programmes.length,
                    itemBuilder: (_, i) {
                      final p = programmes[i],
                          live = p.current(now),
                          ready =
                              replayUrl(
                                current.replay,
                                p,
                                days: current.days,
                                time: now,
                              ) !=
                              null;
                      return ListTile(
                        dense: true,
                        selected: live,
                        selectedTileColor: pale,
                        title: label(
                          p.title,
                          bold: live,
                          max: 1,
                          color: live ? blue : ink,
                        ),
                        subtitle: label(
                          '${p.start.month}/${p.start.day}   ${p.timeline}',
                          size: 12,
                          color: grey,
                          max: 1,
                        ),
                        trailing: live
                            ? label('直播', color: blue)
                            : ready
                            ? const Icon(Icons.replay_rounded, size: 17)
                            : null,
                        onTap: live
                            ? () => choose(current)
                            : ready
                            ? () => choose(current, replay: p)
                            : null,
                      );
                    },
                  ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              controller: field,
              decoration: const InputDecoration(
                hintText: '全频道搜索',
                prefixIcon: Icon(Icons.search, size: 18),
              ),
              onChanged: (s) => setState(() => filter = s.trim()),
            ),
          ),
          if (filter.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15),
              child: DropdownButton<String>(
                value: group,
                isExpanded: true,
                items: [
                  for (final name in groups)
                    DropdownMenuItem(value: name, child: label(name, max: 1)),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => group = v);
                },
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: available.length,
              itemBuilder: (c, i) {
                final item = available[i];
                final selected = current.key == item.key;
                final onNow = item.upcoming(now).now;
                return ListTile(
                  selected: selected,
                  dense: true,
                  selectedTileColor: pale,
                  title: label(
                    item.name,
                    color: selected ? blue : ink,
                    max: 1,
                    bold: selected,
                  ),
                  subtitle: onNow == null
                      ? null
                      : label(onNow.title, color: grey, size: 11, max: 1),
                  trailing: label(
                    '${item.urls.length} 线',
                    color: grey,
                    size: 12,
                  ),
                  onTap: () => choose(item),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
