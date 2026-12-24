part of 'main.dart';

class Watch extends StatefulWidget {
  final J? video;
  final List<Line> lines;
  final List<J>? origins;
  final ValueNotifier<int>? updates;
  final int line, index;
  final String? channel;
  final bool pinned;
  const Watch({
    super.key,
    this.video,
    required this.lines,
    this.origins,
    this.updates,
    this.line = 0,
    this.index = 0,
    this.channel,
    this.pinned = false,
  });
  @override
  State<Watch> createState() => _Watch();
}

class _Watch extends State<Watch> {
  late final player = Player();
  late final controller = VideoController(player);
  late int line = widget.line, index = widget.index;
  late bool pinned = widget.pinned;
  List<Line> get routes => widget.lines;
  Line get current => routes[line];
  Episode get ep => current.episodes[index];
  bool get live => widget.video == null;
  J? origin(int l) => widget.origins?[l] ?? widget.video;
  String get work => live ? 'live:${widget.channel}' : workKey(widget.video!);
  String routeId(int l) =>
      live ? jsonEncode([work, l]) : routeKey(origin(l), routes[l]);
  String routeLabel(int l) {
    final station = origin(l)?['site']?['name'];
    return station != null && widget.origins != null
        ? '$station · ${routes[l].name}'
        : routes[l].name;
  }

  RoutePlan get plan => RoutePlan(
    routes,
    List.generate(routes.length, routeId),
    work,
    routeMemory,
  );
  PlayTarget? adjacent(int delta) =>
      plan.adjacent(line, index, delta, pinned: pinned);
  final parsers = [for (final s in box.active) ...maps(s['parses'])];
  J? parser;
  String url = '', error = '', status = '';
  int generation = 0;
  bool ready = false, started = false, opening = false;
  int lastWritten = -1;
  double speed = 1, effectiveSpeed = 1;
  final rateSampler = _RateSampler();
  Future<FrameSample?>? recoveryFrame;
  int alignmentMs = 0;
  bool adjusting = false;

  Future<void> adjustRate() async {
    if (live || box.data['adaptiveSpeed'] == false || speed <= 1) return;
    final id = generation;
    final requested = speed;
    bool current() => valid(id) && active && started && speed == requested;
    final rate = await rateSampler.poll(player, current);
    if (!current() || rate == null) return;
    await player.setRate(rate);
    if (current()) setState(() => effectiveSpeed = rate);
  }

  void changeSpeed(double rate) {
    rateSampler.reset(rate);
    setState(() => speed = effectiveSpeed = rate);
    player.setRate(rate);
  }

  Timer? timer, openingTimer, recoveryTimer;
  late final AppLifecycleListener lifecycle;
  final subscriptions = <StreamSubscription>[];
  final retries = RetryBudget();
  final startup = Stopwatch(), progress = Stopwatch();
  int lastPosition = 0, resumeTarget = 0, lastSavedSecond = -1;
  bool firstSeekDone = false,
      preloading = false,
      finished = false,
      fromStart = false;
  NextMedia? nextMedia;
  RequestScope? preloadScope, resolveScope;
  int preloadAfter = 0, preloadAttempts = 0;
  void cancelPreload() {
    preloadScope?.cancel();
    preloadScope = null;
    preloading = false;
  }

  PlaybackCues get cues => PlaybackCues.read(box.data);
  bool get canRecover => live || box.data['recover'] != false;
  bool get active => mounted && ready && !finished && error.isEmpty;
  bool valid(int id) => mounted && generation == id;
  void routesAdded() {
    if (!mounted) return;
    setState(() {});
    if (!pinned && canRecover && error.isNotEmpty) {
      final next = alternate();
      if (next != null) recover(next);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.updates?.addListener(routesAdded);
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        save();
        return AppExitResponse.exit;
      },
      onPause: save,
    );
    subscriptions.add(
      player.stream.completed.listen((done) {
        if (!done || !active) return;
        final remaining = player.state.duration.inMilliseconds - lastPosition;
        if (!started || live || remaining > 3000) {
          failed(PlayFailure.stalled);
          return;
        }
        complete();
      }),
    );
    subscriptions.add(player.stream.position.listen(onPosition));
    subscriptions.add(
      player.stream.buffering.listen((waiting) {
        if (waiting && preloading) {
          cancelPreload();
          preloadAfter = lastPosition + 600;
        }
      }),
    );
    subscriptions.add(
      player.stream.playing.listen((playing) {
        if (!active) return;
        if (!playing && started) save();
        progress.reset();
      }),
    );
    subscriptions.add(
      player.stream.error.listen((err) {
        if (!mounted ||
            finished ||
            err.isEmpty ||
            url.isEmpty ||
            error.isNotEmpty ||
            recoveryTimer != null) {
          return;
        }
        // Some decoders report a recoverable warning during normal playback.
        // Let fresh media time cancel this pending error.
        if (started && player.state.playing) return;
        final id = generation;
        recoveryTimer = Timer(const Duration(milliseconds: 850), () {
          recoveryTimer = null;
          if (valid(id) && !finished && (!started || !player.state.playing)) {
            failed(playbackFailure(err));
          }
        });
      }),
    );
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!active || !started) return;
      if (player.state.playing && progress.elapsed.inSeconds >= 12) {
        failed(PlayFailure.stalled);
        return;
      }
      if (!player.state.playing) progress.reset();
      unawaited(adjustRate());
      if (!live && lastPosition ~/ 5000 != lastSavedSecond) {
        lastSavedSecond = lastPosition ~/ 5000;
        save();
      }
    });
    open(line, index);
  }

  void onPosition(Duration position) {
    if (!active ||
        position.inMilliseconds <= 0 ||
        position.inMilliseconds == lastPosition) {
      return;
    }
    if (!started) {
      final state = player.state;
      if ((state.width ?? 0) <= 0 ||
          (state.height ?? 0) <= 0 ||
          !state.playing ||
          state.buffering) {
        return;
      }
      openingTimer?.cancel();
      recoveryTimer?.cancel();
      recoveryTimer = null;
      startup.stop();
      routeMemory.success(
        work,
        routeId(line),
        startup.elapsedMilliseconds,
        remember: !pinned,
      );
      setState(() {
        recoveryFrame = null;
        started = true;
        opening = false;
        error = status = '';
      });
    }
    lastPosition = position.inMilliseconds;
    progress
      ..reset()
      ..start();
    if (live) return;
    final seconds = position.inSeconds,
        duration = player.state.duration.inSeconds;
    if (duration > 0 && !firstSeekDone) {
      firstSeekDone = true;
      final start = cues.start(resumeTarget, duration);
      if (!fromStart && start > seconds + 1 && start > resumeTarget) {
        unawaited(player.seek(Duration(seconds: start)));
        return;
      }
    }
    if (cues.atEnd(seconds, duration) &&
        box.data['auto'] != false &&
        adjacent(1) != null) {
      complete();
      return;
    }
    if (box.data['preload'] != false &&
        box.data['auto'] != false &&
        !preloading &&
        nextMedia == null &&
        lastPosition >= preloadAfter &&
        preloadAttempts < 3 &&
        !player.state.buffering &&
        cues.canPreload(seconds, duration)) {
      unawaited(prepareNext());
    }
  }

  void complete() {
    if (finished || live) return;
    finished = true;
    save(completed: true);
    final next = adjacent(1);
    if (next != null && box.data['auto'] != false) {
      open(next.line, next.index);
    }
  }

  Future<void> prepareNext() async {
    final next = adjacent(1);
    if (next == null) {
      preloadAfter = lastPosition + 2000;
      return;
    }
    preloading = true;
    final op = preloadScope = RequestScope();
    final id = generation;
    final entry = routes[next.line].episodes[next.index];
    try {
      final media = await box.media(
        entry,
        parser,
        origin(next.line),
        routes[next.line].name,
        scope: op,
      );
      if (!op.cancelled && valid(id) && active && !player.state.buffering) {
        nextMedia = NextMedia(next, entry.url, media);
      }
    } catch (_) {
      if (valid(id) && !op.cancelled) preloadAttempts++;
    } finally {
      if (valid(id) && preloadScope == op) {
        cancelPreload();
        preloadAfter = lastPosition + 1200;
      }
    }
  }

  void save({bool completed = false}) {
    if (live || !ready || !started || (!completed && finished)) return;
    final state = player.state;
    final duration = state.duration.inSeconds;
    final pos = completed && duration > 0 ? duration : state.position.inSeconds;
    if (pos <= 0 || pos == lastWritten && !completed) return;
    try {
      box.record('history', {
        ...widget.video!,
        'episode': ep.name,
        'line': current.name,
        'routeKey': routeId(line),
        'position': pos,
        'duration': duration,
        'watchedAt': DateTime.now().toIso8601String(),
        'ratio': duration > 0 ? (pos / duration).clamp(0.0, 1.0) : 0.0,
      });
      lastWritten = pos;
    } on FileSystemException catch (e) {
      if (mounted) toast(friendly(e));
    }
  }

  PlayTarget? alternate() => plan.find(
    ep.name,
    prefer: line,
    excluded: retries.tried,
    pinned: pinned,
    live: live,
  );
  void recover(PlayTarget t) {
    open(
      t.line,
      t.index,
      automatic: true,
      resume: resumeTarget,
      notice: t.line == line ? '正在重连当前线路' : '正在切换至 ${routeLabel(t.line)}',
    );
  }

  void failed(PlayFailure reason) {
    if (!mounted || finished || error.isNotEmpty) return;
    openingTimer?.cancel();
    recoveryTimer?.cancel();
    recoveryTimer = null;
    if (started && lastPosition > 0) {
      resumeTarget = lastPosition ~/ 1000;
      save();
    }
    if (!live && started && box.data['align'] == true) {
      recoveryFrame = _Timeline.capture(player);
    }
    final failedKey = routeId(line);
    routeMemory.failure(
      work,
      failedKey,
      stalled: reason == PlayFailure.stalled,
    );
    final token = ++generation;
    resolveScope?.cancel();
    cancelPreload();
    final reconnect =
        canRecover && !live && retries.allowReconnect(line, reason);
    final next = reconnect
        ? (line: line, index: index)
        : canRecover
        ? alternate()
        : null;
    setState(() {
      ready = started = adjusting = false;
      opening = next != null;
      url = '';
      status = reconnect ? '连接中断，正在重试…' : '正在寻找同一集的备用线路…';
      if (next == null) {
        error = failureHint(reason) + (pinned ? ' · 已锁定线路' : '');
      }
    });
    if (next != null) {
      recoveryTimer = Timer(Duration(milliseconds: reconnect ? 550 : 120), () {
        recoveryTimer = null;
        if (valid(token)) recover(next);
      });
    } else {
      unawaited(player.stop());
    }
  }

  void switchLine(int l) {
    if (l < 0) {
      retries.reset();
      setState(() => pinned = false);
      if (error.isNotEmpty) open(line, index, resume: resumeTarget);
      return;
    }
    final i = live ? 0 : exactEpisode(routes[l].episodes, ep.name);
    if (i == null) {
      toast('该线路未找到对应的「${ep.name}」，请手动选集');
      return;
    }
    setState(() => pinned = true);
    if (l == line && error.isEmpty) return;
    open(l, i, resume: started ? lastPosition ~/ 1000 : resumeTarget);
  }

  Future<void> open(
    int l,
    int i, {
    bool automatic = false,
    bool restart = false,
    int? resume,
    String? notice,
  }) async {
    if (!mounted ||
        l < 0 ||
        l >= routes.length ||
        i < 0 ||
        i >= routes[l].episodes.length) {
      return;
    }
    save();
    final align =
        !live &&
        box.data['align'] == true &&
        l != line &&
        resume != null &&
        resume > 0 &&
        episodeKey(ep.name) == episodeKey(routes[l].episodes[i].name);
    final reference = align
        ? (started ? _Timeline.capture(player) : recoveryFrame)
        : null;
    if (!automatic) recoveryFrame = null;
    final id = ++generation;
    resolveScope?.cancel();
    final op = resolveScope = RequestScope();
    cancelPreload();
    preloadAttempts = preloadAfter = 0;
    openingTimer?.cancel();
    recoveryTimer?.cancel();
    recoveryTimer = null;
    if (!automatic) retries.reset();
    retries.tried.add(l);
    final cached = nextMedia;
    nextMedia = null;
    final item = routes[l].episodes[i];
    final prev = live ? null : box.find('history', widget.video!);
    resumeTarget = restart || live ? 0 : resume ?? resumeSeconds(prev, item);
    final startAt = resumeTarget;
    final pickedParser = parser;
    setState(() {
      ready = started = finished = firstSeekDone = preloading = false;
      opening = true;
      adjusting = false;
      alignmentMs = 0;
      effectiveSpeed = speed;
      rateSampler.reset(speed);
      fromStart = restart;
      error = url = '';
      line = l;
      index = i;
      lastWritten = lastSavedSecond = -1;
      lastPosition = 0;
      status = notice ?? '正在加载 ${routeLabel(l)}…';
    });
    startup
      ..reset()
      ..start();
    openingTimer = Timer(Duration(seconds: live ? 8 : 20), () {
      if (valid(id) && !started) failed(PlayFailure.timeout);
    });
    try {
      final frame = await reference;
      if (!valid(id)) return;
      await player.stop();
      if (!valid(id)) return;
      final media = live
          ? (url: item.url, headers: box.headers(item.url))
          : !automatic &&
                cached != null &&
                cached.matches((line: l, index: i), item.url, DateTime.now())
          ? cached.media
          : await box.media(
              item,
              pickedParser,
              origin(l),
              routes[l].name,
              scope: op,
            );
      if (!valid(id)) return;
      url = media.url;
      await player.open(
        Media(
          url,
          httpHeaders: media.headers,
          start: startAt > 0 ? Duration(seconds: startAt) : null,
        ),
        play: frame == null,
      );
      if (!valid(id)) return;
      if (frame != null) {
        setState(() {
          adjusting = true;
          status = '正在对齐播放进度…';
        });
        final delta = await _Timeline.align(player, frame, () => valid(id));
        if (!valid(id)) return;
        alignmentMs = delta;
        if (delta != 0) resumeTarget = (frame.milliseconds + delta) ~/ 1000;
        await player.play();
        if (!valid(id)) return;
      }
      setState(() {
        ready = true;
        adjusting = false;
      });
      if (!live && player.state.rate != speed) await player.setRate(speed);
    } catch (e) {
      if (valid(id)) failed(playbackFailure(e));
    }
  }

  void navigate(int delta) {
    if (live) return;
    final target = adjacent(delta);
    if (target != null) open(target.line, target.index);
  }

  String routeInfo(int i) {
    final stats = routeMemory.stats(routeId(i));
    return [
      routeLabel(i),
      if (stats?.latency != null) '${stats!.latency} ms',
      if ((stats?.failures ?? 0) > 0) '失败 ${stats!.failures} 次',
    ].join(' · ');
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
    resolveScope?.cancel();
    cancelPreload();
    recoveryTimer?.cancel();
    widget.updates?.removeListener(routesAdded);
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
      initialValue: pinned ? line : -1,
      onSelected: switchLine,
      itemBuilder: (_) => [
        const PopupMenuItem(value: -1, child: Text('自动选线')),
        for (int i = 0; i < routes.length; i++)
          PopupMenuItem(value: i, child: label(routeInfo(i), max: 2)),
      ],
      child: option(
        routeLabel(line),
        icon: pinned ? Icons.lock_outline : Icons.alt_route_rounded,
      ),
    ),
    if (!live) ...[
      IconButton(
        tooltip: '上一集',
        onPressed: adjacent(-1) != null ? () => navigate(-1) : null,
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
        onPressed: adjacent(1) != null ? () => navigate(1) : null,
        icon: const Icon(Icons.skip_next_rounded),
      ),
      PopupMenuButton<double>(
        tooltip: '播放速度',
        initialValue: speed,
        onSelected: changeSpeed,
        itemBuilder: (_) => [
          for (final v in const [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
            PopupMenuItem(value: v, child: Text('$v ×')),
        ],
        child: option(
          effectiveSpeed == speed ? '$speed ×' : '$effectiveSpeed × · 自动',
        ),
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
            nextMedia = null;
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
        navigate(1);
      },
      const SingleActivator(LogicalKeyboardKey.pageUp): () {
        navigate(-1);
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
                if (adjusting) const ColoredBox(color: Colors.black),
                if (opening && error.isEmpty)
                  IgnorePointer(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 104),
                        child: label(status, color: Colors.white70, max: 1),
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
                  btn('重试', () => open(line, index, resume: resumeTarget)),
                  if (widget.lines.length > 1) ...[
                    gap,
                    btn('恢复自动选线', () => switchLine(-1), primary: true),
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
