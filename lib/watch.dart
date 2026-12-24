part of 'main.dart';

class Watch extends StatefulWidget {
  final J? video;
  final List<Line> lines;
  final List<J>? origins;
  final ValueNotifier<int>? updates;
  final int line, index;
  final String? channel;
  final File? localFile;
  factory Watch.file(File file, {Key? key}) {
    final name = file.uri.pathSegments.last;
    return Watch(
      key: key,
      localFile: file,
      video: {
        'site': {'uid': 'local', 'name': '本地'},
        'vod_id': name,
        'vod_name': name,
      },
      lines: [
        (name: '本地文件', episodes: [(name: '正片', url: file.uri.toString())]),
      ],
    );
  }
  final LiveTuner? tuner;
  final bool pinned;
  const Watch({
    super.key,
    this.video,
    this.localFile,
    required this.lines,
    this.origins,
    this.updates,
    this.line = 0,
    this.index = 0,
    this.channel,
    this.tuner,
    this.pinned = false,
  });
  @override
  State<Watch> createState() => _Watch();
}

class _Watch extends State<Watch> {
  late final player = Player(
    configuration: const PlayerConfiguration(libass: true),
  );
  late final controller = VideoController(player);
  late int line = widget.line, index = widget.index;
  late bool pinned = widget.pinned;
  late List<Line> routes = widget.lines;
  LiveTuner? get tuner => widget.tuner;
  String get channelName => tuner?.name ?? widget.channel ?? '直播';
  void tune(Broadcast channel, {Programme? programme}) {
    final unit = tuner;
    if (unit == null) return;
    final target = unit.tune(channel, programme: programme);
    if (target == null) {
      toast('没有可用的回看地址');
      return;
    }
    pinned = false;
    routes = target.lines;
    open(target.index, 0);
  }

  Line get current => routes[line];
  Episode get ep => current.episodes[index];
  bool get live => widget.video == null;
  bool get local => widget.localFile != null;
  bool get onAir => live && tuner?.replay == null;
  J? origin(int l) => widget.origins?[l] ?? widget.video;
  String get work => live
      ? 'live:${tuner?.current.key ?? widget.channel}'
      : workKey(widget.video!);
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
  PlayTarget? adjacent(int delta, {bool automatic = false}) {
    final total = number(widget.video?['vod_total'], 0, max: 100000);
    return plan.adjacent(
      line,
      index,
      delta,
      pinned: pinned,
      automatic: automatic,
      total: total > 0 ? total : null,
    );
  }

  final parsers = [for (final s in box.active) ...maps(s['parses'])];
  J? parser;
  J? parserFor(int target) {
    if (target == line || identical(origin(target), origin(line))) {
      return parser;
    }
    final uid = str(origin(line)?['site']?['uid']);
    return uid.isNotEmpty && uid == origin(target)?['site']?['uid']
        ? parser
        : null;
  }

  String url = '', error = '', status = '';
  int generation = 0;
  bool renderReady = false, userPaused = false;
  int get resumePosition => started ? lastPosition ~/ 1000 : resumeTarget;

  // Pausing while a resolver or a scheduled retry is still pending must not
  // start new audio in a minimized window. A later play reopens the same item.
  Future<void> pauseForUser() async {
    openingTimer?.cancel();
    recoveryTimer?.cancel();
    recoveryTimer = null;
    cancelPreload();
    final pending = !ready && opening;
    if (pending) {
      generation++;
      resolveScope?.cancel();
      recoveryFrame = null;
      url = '';
      selected = null;
    }
    setState(() {
      userPaused = true;
      opening = adjusting = false;
    });
    await player.pause();
    if (mounted) save();
  }

  void _startDeadline(int id) {
    openingTimer?.cancel();
    openingTimer = Timer(Duration(seconds: live ? 8 : 20), () {
      if (valid(id) && !started) failed(PlayFailure.timeout);
    });
  }

  Future<void> resumeForUser() async {
    if (!ready) {
      if (!opening) await open(line, index, resume: resumeTarget);
      return;
    }
    final id = generation;
    setState(() {
      userPaused = false;
      opening = !started;
    });
    if (!started) _startDeadline(id);
    try {
      await player.play();
    } catch (e) {
      if (valid(id)) failed(playbackFailure(e));
    }
  }

  bool ready = false, started = false, opening = false;
  int lastWritten = -1;
  double speed = 1, effectiveSpeed = 1;
  final rateSampler = _RateSampler();
  Future<FrameSample?>? recoveryFrame;
  int alignmentMs = 0;
  bool adjusting = false;

  Future<void> adjustRate() async {
    if (live ||
        box.data['adaptiveSpeed'] == false ||
        speed <= 1 ||
        viewKey.currentState?.holding == true) {
      return;
    }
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
  Variants variants = {};
  ResolvedMedia? selected;
  bool readingQuality = false;
  Future<void> readQuality() async {
    final output = selected;
    if (output == null || readingQuality) return;
    final id = generation;
    setState(() => readingQuality = true);
    try {
      var base = output.url;
      final playlist = await box.get(
        output.url,
        resolved: (url) => base = url,
        extra: output.headers,
        scope: resolveScope,
        limit: 1024 * 1024,
      );
      if (!valid(id)) return;
      final choices = hlsQualities(
        playlist,
        base,
        scopedHeaders(output.url, base, output.headers),
      );
      if (choices.isEmpty) {
        toast('此列表未提供多档画质');
        return;
      }
      setState(() => variants = {'自动': output, ...choices});
    } catch (e) {
      if (valid(id)) toast(friendly(e));
    } finally {
      if (valid(id)) setState(() => readingQuality = false);
    }
  }

  void chooseQuality(String name) {
    final value = variants[name];
    if (value == null || value == selected) return;
    open(
      line,
      index,
      resume: resumePosition,
      preservePause: true,
      quality: value,
    );
  }

  RequestScope? preloadScope, resolveScope;
  int preloadAfter = 0, preloadAttempts = 0;
  void cancelPreload() {
    preloadScope?.cancel();
    preloadScope = null;
    preloading = false;
  }

  PlaybackCues get cues => PlaybackCues.read(box.data);
  bool get canRecover =>
      !userPaused && !local && (live || box.data['recover'] != false);
  bool get active => mounted && ready && !finished && error.isEmpty;
  bool valid(int id) => mounted && generation == id;
  void routesAdded() {
    if (!mounted) return;
    final next = nextMedia;
    if (next != null && adjacent(1, automatic: true) != next.target) {
      nextMedia = null;
      preloadAfter = 0;
    }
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
    unawaited(
      controller.waitUntilFirstFrameRendered.then(
        (_) {
          if (mounted) renderReady = true;
        },
        onError: (_) {
          if (mounted && !started && ready) failed(PlayFailure.decode);
        },
      ),
    );
    lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        save();
        return AppExitResponse.exit;
      },
      onPause: save,
    );
    subscriptions.add(
      player.stream.completed.listen((done) {
        if (!done || !active || userPaused) return;
        if (started && live && tuner?.replay != null) {
          tune(tuner!.current);
          return;
        }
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
            userPaused ||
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
      if (!active || !started || userPaused) return;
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
    if (userPaused) {
      if (started) lastPosition = position.inMilliseconds;
      return;
    }
    if (!started) {
      final state = player.state;
      bool real(String id) => id != 'auto' && id != 'no';
      final audioOnly =
          position.inMilliseconds >= 600 &&
          !state.tracks.video.any((t) => real(t.id)) &&
          state.tracks.audio.any((t) => real(t.id));
      if ((!audioOnly &&
              (!renderReady ||
                  (state.width ?? 0) <= 0 ||
                  (state.height ?? 0) <= 0)) ||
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
        adjacent(1, automatic: true) != null) {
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
    final next = adjacent(1, automatic: true);
    if (next != null && box.data['auto'] != false) {
      open(next.line, next.index);
    }
  }

  Future<void> prepareNext() async {
    final next = adjacent(1, automatic: true);
    if (next == null) {
      preloadAfter = lastPosition + 2000;
      return;
    }
    preloading = true;
    final op = preloadScope = RequestScope();
    final id = generation;
    final entry = routes[next.line].episodes[next.index];
    try {
      final choices = <String, ResolvedMedia>{};
      final media = await box.media(
        entry,
        parserFor(next.line),
        origin(next.line),
        routes[next.line].name,
        scope: op,
        qualities: choices,
      );
      if (!op.cancelled &&
          valid(id) &&
          active &&
          !player.state.buffering &&
          adjacent(1, automatic: true) == next) {
        nextMedia = NextMedia(next, entry.url, media, choices);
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
    if (live || local || !ready || !started || (!completed && finished)) return;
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
    if (l == line && error.isEmpty && (ready || recoveryTimer == null)) return;
    open(l, i, resume: resumePosition, preservePause: true);
  }

  Future<void> open(
    int l,
    int i, {
    bool automatic = false,
    bool restart = false,
    bool preservePause = false,
    int? resume,
    String? notice,
    ResolvedMedia? quality,
  }) async {
    if (!mounted ||
        l < 0 ||
        l >= routes.length ||
        i < 0 ||
        i >= routes[l].episodes.length) {
      return;
    }
    save();
    final hold =
        preservePause &&
        (userPaused || started && !finished && !player.state.playing);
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
    final choices = quality == null ? <String, ResolvedMedia>{} : variants;
    selected = null;
    variants = {};
    readingQuality = false;
    nextMedia = null;
    final item = routes[l].episodes[i];
    final prev = live || local ? null : box.find('history', widget.video!);
    resumeTarget = restart || live ? 0 : resume ?? resumeSeconds(prev, item);
    final startAt = resumeTarget;
    final pickedParser = parserFor(l);
    setState(() {
      parser = pickedParser;
      ready = started = finished = firstSeekDone = preloading = false;
      userPaused = hold;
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
    _startDeadline(id);
    try {
      final frame = await reference;
      if (!valid(id)) return;
      await player.stop();
      if (!valid(id)) return;
      final reusable =
          !automatic &&
          cached != null &&
          cached.matches((line: l, index: i), item.url, DateTime.now());
      if (reusable && quality == null) choices.addAll(cached.variants);
      final media =
          quality ??
          (local
              ? (
                  url: widget.localFile!.uri.toString(),
                  headers: <String, String>{},
                )
              : live
              ? (
                  url: item.url,
                  headers: {
                    ...box.headers(item.url),
                    ...?tuner?.current.headersFor(item.url),
                  },
                )
              : reusable
              ? cached.media
              : await box.media(
                  item,
                  pickedParser,
                  origin(l),
                  routes[l].name,
                  scope: op,
                  qualities: choices,
                ));
      if (!valid(id)) return;
      url = media.url;
      selected = media;
      variants = choices;
      await player.open(
        Media(
          url,
          httpHeaders: media.headers,
          start: startAt > 0 ? Duration(seconds: startAt) : null,
        ),
        play: frame == null && !hold,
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
        if (!hold) await player.play();
        if (!valid(id)) return;
      }
      if (hold) openingTimer?.cancel();
      setState(() {
        ready = true;
        opening = !hold;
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
      if (!local && !web(url.isEmpty ? ep.url : url)) {
        throw const FormatException('请先取得可播放的网址');
      }
      final path = str(box.data['external']);
      final exe = [
        path,
        r'C:\Program Files\VideoLAN\VLC\vlc.exe',
        r'C:\Program Files\DAUM\PotPlayer\PotPlayerMini64.exe',
        r'C:\Program Files\mpv\mpv.exe',
      ].where((p) => p.isNotEmpty && File(p).existsSync()).firstOrNull;
      if (exe == null) throw Exception('请在设置中选择外部播放器 EXE');
      await Process.start(exe, [
        local
            ? widget.localFile!.path
            : url.isEmpty
            ? ep.url
            : url,
      ], mode: ProcessStartMode.detached);
      if (mounted) await pauseForUser();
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

  final viewKey = GlobalKey<_PlayerViewState>();
  Future<void> selectParser(int i) async {
    final selection = i < 0 ? null : parsers[i];
    if (selection != null) {
      final id = generation;
      final host = Uri.tryParse(str(selection['url']))?.host;
      if (host == null || host.isEmpty) {
        toast('接口地址不正确');
        return;
      }
      final purpose = mediaProxy(selection) ? '媒体转发' : '解析';
      final accepted = await confirm(
        context,
        '将当前站点的播放地址发送给 $host 进行$purpose？可能包含临时签名。此选择对当前播放页内的同站切集和预取生效，切换站点时恢复自动。',
      );
      if (!accepted || !valid(id)) return;
    }
    nextMedia = null;
    parser = selection;
    open(line, index, resume: resumePosition, preservePause: true);
  }

  @override
  Widget build(BuildContext context) => _PlayerView(this, key: viewKey);
}
