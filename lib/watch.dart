part of 'main.dart';

class Watch extends StatefulWidget {
  final J? video;
  final List<Line> lines;
  final int line, index;
  final String? channel;
  const Watch({
    super.key,
    this.video,
    required this.lines,
    this.line = 0,
    this.index = 0,
    this.channel,
  });
  @override
  State<Watch> createState() => _Watch();
}

class _Watch extends State<Watch> {
  late final player = Player();
  late final controller = VideoController(player);
  late int line = widget.line, index = widget.index;
  Line get current => widget.lines[line];
  Episode get ep => current.episodes[index];
  bool get live => widget.video == null;
  final parsers = [for (final s in box.active) ...maps(s['parses'])];
  J? parser;
  String url = '', error = '';
  int generation = 0;
  bool ready = false, started = false, opening = false;
  int lastWritten = -1;
  double speed = 1;
  Timer? timer, openingTimer;
  late final AppLifecycleListener lifecycle;
  final subscriptions = <StreamSubscription>[];
  final tried = <int>{};
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        save();
        return AppExitResponse.exit;
      },
      onPause: save,
    );
    subscriptions.add(
      player.stream.completed.listen((done) {
        if (!mounted || !done || !ready || live || !started) return;
        save(completed: true);
        if (index + 1 < current.episodes.length && box.data['auto'] != false) {
          open(line, index + 1);
        }
      }),
    );
    subscriptions.add(
      player.stream.position.listen((position) {
        if (!mounted || !ready || position.inMilliseconds <= 0) return;
        if (!started) {
          openingTimer?.cancel();
          setState(() {
            started = true;
            opening = false;
            error = '';
          });
        }
      }),
    );
    subscriptions.add(
      player.stream.playing.listen((playing) {
        if (mounted && !playing && started && ready) save();
      }),
    );
    subscriptions.add(
      player.stream.error.listen((err) {
        if (!mounted || err.isEmpty || url.isEmpty) return;
        if (started && player.state.playing) return;
        setState(() => error = err);
      }),
    );
    timer = Timer.periodic(const Duration(seconds: 5), (_) => save());
    open(line, index);
  }

  void save({bool completed = false}) {
    if (live || !ready || !started) return;
    final currentState = player.state;
    final dur = currentState.duration.inSeconds;
    final pos = (completed || currentState.completed) && dur > 0
        ? dur
        : currentState.position.inSeconds;
    if (pos <= 0 || pos == lastWritten) return;
    try {
      box.record('history', {
        ...widget.video!,
        'episode': ep.name,
        'line': current.name,
        'position': pos,
        'duration': dur,
        'watchedAt': DateTime.now().toIso8601String(),
        'ratio': dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0,
      });
      lastWritten = pos;
    } on FileSystemException catch (e) {
      if (mounted) toast(friendly(e));
    }
  }

  void switchLine(int l) {
    if (l == line) return;
    final i = live
        ? 0
        : matchEpisode(widget.lines[l].episodes, ep.name, fallback: index);
    open(l, i);
  }

  Future<void> open(
    int l,
    int i, {
    bool automatic = false,
    bool restart = false,
  }) async {
    save();
    final id = ++generation;
    openingTimer?.cancel();
    if (!automatic) tried.clear();
    tried.add(l);
    setState(() {
      ready = started = false;
      opening = true;
      error = url = '';
      line = l;
      index = i;
      lastWritten = -1;
    });
    bool active() => mounted && generation == id;
    try {
      await player.stop();
      if (!active()) return;
      final u = live ? ep.url : await box.resolve(ep.url, parser);
      if (!active()) return;
      url = u;
      final prev = live ? null : box.find('history', widget.video!);
      final resume = restart ? 0 : resumeSeconds(prev, ep);
      openingTimer = Timer(Duration(seconds: live ? 8 : 20), () {
        if (!active() || started) return;
        if (live) {
          final alt = widget.lines.indexed
              .where((p) => !tried.contains(p.$1))
              .firstOrNull;
          if (alt != null) {
            toast('当前线路未响应，切换至 ${alt.$2.name}');
            open(alt.$1, 0, automatic: true);
            return;
          }
        }
        setState(() {
          opening = false;
          if (error.isEmpty) error = '等待播放超时，请重试或切换线路';
        });
      });
      await player.open(
        Media(
          u,
          httpHeaders: box.headers(u),
          start: resume > 0 ? Duration(seconds: resume) : null,
        ),
      );
      if (!active()) return;
      setState(() => ready = true);
      if (!live && speed != 1) await player.setRate(speed);
    } catch (e) {
      if (active()) {
        openingTimer?.cancel();
        setState(() {
          opening = false;
          error = friendly(e);
        });
      }
    }
  }

  Future<void> external() async {
    try {
      final path = str(box.data['external']);
      final exe = [
        path,
        r'C:\Program Files\VideoLAN\VLC\vlc.exe',
        r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
        r'C:\Program Files\mpv\mpv.exe',
      ].where((p) => p.isNotEmpty && File(p).existsSync()).firstOrNull;
      if (exe == null) throw Exception('请在设置中选择外部播放器 EXE');
      await Process.start(exe, [
        url.isEmpty ? ep.url : url,
      ], mode: ProcessStartMode.detached);
      if (mounted) await player.pause();
    } catch (e) {
      toast(e);
    }
  }

  @override
  void dispose() {
    save();
    generation++;
    timer?.cancel();
    openingTimer?.cancel();
    lifecycle.dispose();
    for (final s in subscriptions) {
      s.cancel();
    }
    player.dispose();
    super.dispose();
  }

  Future<void> pickEpisode() async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) =>
          _EpisodeList(episodes: current.episodes, index: index),
    );
    if (chosen != null && mounted && chosen != index) open(line, chosen);
  }

  Widget option(String text, {IconData? icon}) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 168),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: pale,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: blue, size: 16),
            const SizedBox(width: 6),
          ],
          Flexible(child: label(text, color: blue, bold: true, max: 1)),
          const Icon(Icons.expand_more, color: blue, size: 16),
        ],
      ),
    );
  }

  Widget controls() => flow([
    PopupMenuButton<int>(
      tooltip: '切换线路',
      initialValue: line,
      onSelected: switchLine,
      itemBuilder: (_) => [
        for (final (i, l) in widget.lines.indexed)
          PopupMenuItem(value: i, child: label(l.name, max: 1)),
      ],
      child: option(current.name, icon: Icons.alt_route_rounded),
    ),
    if (!live) ...[
      IconButton(
        tooltip: '上一集',
        onPressed: index > 0 ? () => open(line, index - 1) : null,
        icon: const Icon(Icons.skip_previous_rounded),
      ),
      Tooltip(
        message: '选集',
        child: TextButton.icon(
          onPressed: pickEpisode,
          icon: const Icon(Icons.grid_view_rounded, size: 16),
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: label(ep.name, max: 1, color: blue),
          ),
        ),
      ),
      IconButton(
        tooltip: '下一集',
        onPressed: index + 1 < current.episodes.length
            ? () => open(line, index + 1)
            : null,
        icon: const Icon(Icons.skip_next_rounded),
      ),
      PopupMenuButton<double>(
        tooltip: '播放速度',
        initialValue: speed,
        onSelected: (rate) {
          player.setRate(rate);
          setState(() => speed = rate);
        },
        itemBuilder: (_) => [
          for (final v in const [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
            PopupMenuItem(value: v, child: Text('$v ×')),
        ],
        child: option('$speed ×'),
      ),
      IconButton(
        tooltip: '从头播放',
        onPressed: () => open(line, index, restart: true),
        icon: const Icon(Icons.replay_rounded),
      ),
      if (parsers.isNotEmpty)
        PopupMenuButton<int>(
          tooltip: '选择解析接口',
          onSelected: (i) {
            parser = i < 0 ? null : parsers[i];
            open(line, index);
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: -1, child: Text('自动 / 直连')),
            for (final (i, p) in parsers.indexed)
              PopupMenuItem(value: i, child: label(p['name'], max: 1)),
          ],
          child: option(parser?['name'] ?? '解析接口'),
        ),
    ],
  ]);

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.pageDown): () {
        if (!live && index + 1 < current.episodes.length) open(line, index + 1);
      },
      const SingleActivator(LogicalKeyboardKey.pageUp): () {
        if (!live && index > 0) open(line, index - 1);
      },
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
          Navigator.maybePop(context),
    },
    child: Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                btn(
                  '返回',
                  () => Navigator.maybePop(context),
                  icon: Icons.arrow_back,
                ),
                gap,
                Expanded(
                  child: label(
                    widget.channel ?? '${title(widget.video!)}  ·  ${ep.name}',
                    bold: true,
                    size: 16,
                    max: 1,
                  ),
                ),
                if (live) ...[label('直播', color: Colors.red, bold: true), gap],
                IconButton(
                  tooltip: '复制播放地址',
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: url.isEmpty ? ep.url : url),
                    );
                    toast('播放地址已复制');
                  },
                  icon: const Icon(Icons.copy_outlined, size: 19),
                ),
                gap,
                btn('外部播放', external, icon: Icons.open_in_new),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: Colors.black,
                  child: Video(
                    controller: controller,
                    controls: MaterialDesktopVideoControls,
                  ),
                ),
                if (opening && error.isEmpty)
                  IgnorePointer(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 104),
                        child: label(
                          '正在加载 ${current.name}…',
                          color: Colors.white70,
                          max: 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(child: label(error, color: Colors.red, max: 2)),
                  gap,
                  btn('重试', () => open(line, index)),
                  if (widget.lines.length > 1) ...[
                    gap,
                    btn(
                      '换一条线路',
                      () => switchLine((line + 1) % widget.lines.length),
                      primary: true,
                    ),
                  ],
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: controls(),
          ),
        ],
      ),
    ),
  );
}

class _EpisodeList extends StatefulWidget {
  final List<Episode> episodes;
  final int index;
  const _EpisodeList({required this.episodes, required this.index});
  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  late final scroll = ScrollController(
    initialScrollOffset: widget.index > 3 ? (widget.index - 3) * 44.0 : 0,
  );
  String filter = '';
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.episodes.indexed
        .where((e) => e.$2.name.toLowerCase().contains(filter))
        .toList();
    return AlertDialog(
      title: Text('选集 · 共 ${widget.episodes.length} 集'),
      content: SizedBox(
        width: 360,
        height: 400,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(
                hintText: '筛选剧集',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) {
                if (scroll.hasClients) scroll.jumpTo(0);
                setState(() => filter = v.trim().toLowerCase());
              },
            ),
            gap,
            Expanded(
              child: entries.isEmpty
                  ? empty('无匹配结果')
                  : ListView.builder(
                      itemExtent: 44,
                      controller: scroll,
                      itemCount: entries.length,
                      itemBuilder: (c, i) {
                        final (idx, e) = entries[i];
                        return ListTile(
                          dense: true,
                          selected: idx == widget.index,
                          selectedTileColor: pale,
                          title: label(
                            e.name,
                            bold: idx == widget.index,
                            max: 1,
                          ),
                          trailing: idx == widget.index
                              ? const Icon(Icons.play_arrow_rounded)
                              : null,
                          onTap: () => Navigator.pop(context, idx),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [btn('关闭', () => Navigator.pop(context))],
    );
  }
}
