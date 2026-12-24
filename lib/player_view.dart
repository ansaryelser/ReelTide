part of 'main.dart';

enum _Mode { normal, fullscreen, mini }

class _PlayerView extends StatefulWidget {
  final _Watch playback;
  const _PlayerView(this.playback, {super.key});
  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView> {
  _Watch get s => widget.playback;
  Player get player => s.player;
  String get heading =>
      s.live ? s.channelName : '${title(s.widget.video!)}   ·   ${s.ep.name}';
  static const window = MethodChannel('reeltide/window');
  _Mode mode = _Mode.normal;
  bool get full => mode == _Mode.fullscreen;
  bool get mini => mode == _Mode.mini;
  bool switching = false,
      overlay = false,
      visible = true,
      holding = false,
      scrubbing = false;
  bool side = box.data['panel'] != false;
  bool get canDock =>
      mode == _Mode.normal && MediaQuery.sizeOf(context).width >= 1030;
  bool get docked => canDock && side;
  int tabIndex = 0;
  double oldVolume = 65;
  double? preview, dragFrom;
  double dragPixels = 0;
  int? lastOpen;
  BoxFit fit = BoxFit.contain;
  Timer? hideTimer, messageTimer, tap;
  Offset? tapPoint;
  String message = '';
  final focus = FocusNode();
  final subscriptions = <StreamSubscription>[];
  final speeds = const [.5, .75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.25, 2.5, 3.0];
  final dockScroll = ScrollController();
  late final textTracks = _TimedText(this);
  BuildContext get routeContext => context;
  void redraw(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    lastOpen = s.generation;
    FocusManager.instance.addEarlyKeyEventHandler(keyHandler);
    for (final stream in [
      player.stream.playing,
      player.stream.buffering,
      player.stream.tracks,
      player.stream.track,
    ]) {
      subscriptions.add(
        stream.listen((_) {
          if (!mounted) return;
          setState(() {});
          if (!player.state.playing) {
            reveal();
          }
        }),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        reveal();
        scrollToCurrent();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (overlay && canDock) {
      overlay = false;
      side = true;
    }
  }

  @override
  void didUpdateWidget(covariant _PlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (lastOpen != s.generation) {
      textTracks.changed();
      lastOpen = s.generation;
      tap?.cancel();
      holding = scrubbing = false;
      dragFrom = preview = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          scrollToCurrent();
          reveal();
        }
      });
    }
    if (s.started && s.active && textTracks.loaded != s.generation) {
      unawaited(textTracks.apply(s.generation));
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(keyHandler);
    for (final sub in subscriptions) {
      sub.cancel();
    }
    if (mode != _Mode.normal || switching) {
      unawaited(window.invokeMethod<void>('normal'));
    }
    hideTimer?.cancel();
    messageTimer?.cancel();
    tap?.cancel();
    focus.dispose();
    dockScroll.dispose();
    textTracks.dispose();
    super.dispose();
  }

  void scrollToCurrent() {
    if (!dockScroll.hasClients || tabIndex != 0 || s.live) return;
    final offset = (s.index ~/ 3) * 46.0 - 46;
    dockScroll.jumpTo(offset.clamp(0.0, dockScroll.position.maxScrollExtent));
  }

  void reveal() {
    if (!mounted) return;
    if (!visible) setState(() => visible = true);
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(milliseconds: 2700), () {
      if (mounted && player.state.playing && !scrubbing && !overlay) {
        setState(() => visible = false);
      }
    });
  }

  void hint(String text) {
    if (!mounted) return;
    messageTimer?.cancel();
    setState(() => message = text);
    messageTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => message = '');
    });
  }

  Future<void> display(String name) async {
    if (switching || mode.name == name) return;
    final target = _Mode.values.byName(name);
    switching = true;
    tap?.cancel();
    try {
      await window.invokeMethod<void>(name);
      if (mounted) {
        setState(() {
          mode = target;
          overlay = false;
        });
        focus.requestFocus();
        reveal();
      }
    } on PlatformException catch (_) {
      hint('窗口切换失败');
    } finally {
      switching = false;
    }
  }

  void fullscreen() => display(full ? 'normal' : 'fullscreen');
  void panelAt([int? section]) {
    if (mini) return;
    setState(() {
      if (section != null) tabIndex = section;
      if (canDock) {
        side = section != null || !side;
        box.data['panel'] = side;
        saveChanges();
        overlay = false;
      } else {
        overlay = section != null || !overlay;
      }
    });
    reveal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) scrollToCurrent();
    });
  }

  void closeOverlay() {
    setState(() => overlay = false);
    focus.requestFocus();
    reveal();
  }

  void back() {
    if (overlay) {
      closeOverlay();
    } else if (mode != _Mode.normal) {
      display('normal');
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> minimize() async {
    tap?.cancel();
    if (holding) hold(false);
    await s.pauseForUser();
    if (mounted) await window.invokeMethod<void>('minimize');
  }

  void toggle() {
    if (s.error.isNotEmpty) {
      s.open(s.line, s.index, resume: s.resumeTarget);
      return;
    }
    if (s.finished || s.ready && player.state.completed) {
      s.open(s.line, s.index, restart: true);
      return;
    }
    if (s.userPaused || s.ready && !player.state.playing) {
      unawaited(s.resumeForUser());
      hint('继续播放');
    } else if (s.ready || s.opening) {
      unawaited(s.pauseForUser());
      hint('已暂停');
    }
    reveal();
  }

  void click(Offset point) {
    if (overlay) {
      closeOverlay();
      return;
    }
    focus.requestFocus();
    reveal();
    if (tap?.isActive == true &&
        tapPoint != null &&
        (tapPoint! - point).distance < 30) {
      tap?.cancel();
      fullscreen();
      return;
    }
    tap?.cancel();
    tapPoint = point;
    final id = s.generation;
    tap = Timer(const Duration(milliseconds: 225), () {
      if (s.valid(id)) toggle();
    });
  }

  void volume(double n) {
    final value = n.clamp(0.0, 100.0);
    if (player.state.volume > 0) oldVolume = player.state.volume;
    player.setVolume(value);
    hint(value == 0 ? '静音' : '音量 ${value.round()}%');
    reveal();
  }

  void mute() => volume(player.state.volume > 0 ? 0 : oldVolume);
  void speed(double rate) {
    if (s.live) return;
    s.changeSpeed(rate);
    hint('倍速 $rate ×');
  }

  void zoom() {
    setState(
      () => fit = switch (fit) {
        BoxFit.contain => BoxFit.cover,
        BoxFit.cover => BoxFit.fill,
        _ => BoxFit.contain,
      },
    );
    hint(switch (fit) {
      BoxFit.contain => '完整显示',
      BoxFit.cover => '裁切铺满',
      _ => '拉伸填充',
    });
  }

  void seek(double time) {
    if (s.onAir || !s.ready) return;
    final total = player.state.duration.inMilliseconds;
    if (total <= 0) return;
    final target = Duration(milliseconds: time.round().clamp(0, total - 1));
    if (s.finished) {
      s.open(s.line, s.index, resume: target.inSeconds);
      return;
    }
    s.rateSampler.governor.clearSamples();
    player.seek(target);
    hint(clockText(target.inSeconds));
    reveal();
  }

  void step(int delta) =>
      seek(player.state.position.inMilliseconds + delta * 1000.0);
  void skip(int delta) {
    if (!s.live) {
      s.navigate(delta);
    } else if (s.tuner != null) {
      s.tune(s.tuner!.adjacent(delta));
    }
  }

  KeyEventResult keyHandler(KeyEvent e) {
    if (!mounted ||
        e is KeyUpEvent ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final contextOfFocus = FocusManager.instance.primaryFocus?.context;
    final typing =
        contextOfFocus?.widget is EditableText ||
        contextOfFocus?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (k == LogicalKeyboardKey.escape) {
      if (typing) {
        focus.requestFocus();
      } else if (e is KeyDownEvent) {
        back();
      }
      return KeyEventResult.handled;
    }
    if (typing || keyboard.isControlPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (keyboard.isAltPressed) {
      if (k != LogicalKeyboardKey.arrowLeft) return KeyEventResult.ignored;
      if (e is KeyDownEvent) back();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      volume(player.state.volume + (k == LogicalKeyboardKey.arrowUp ? 5 : -5));
    } else if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      step(
        (keyboard.isShiftPressed ? 30 : 5) *
            (k == LogicalKeyboardKey.arrowRight ? 1 : -1),
      );
    } else if (e is KeyDownEvent) {
      switch (k) {
        case LogicalKeyboardKey.space:
        case LogicalKeyboardKey.keyK:
          toggle();
        case LogicalKeyboardKey.keyF:
        case LogicalKeyboardKey.f11:
          fullscreen();
        case LogicalKeyboardKey.keyM:
          mute();
        case LogicalKeyboardKey.keyD:
          if (!mini) textTracks.toggle();
        case LogicalKeyboardKey.keyZ:
          zoom();
        case LogicalKeyboardKey.keyB:
          minimize();
        case LogicalKeyboardKey.keyN:
        case LogicalKeyboardKey.pageDown:
          skip(1);
        case LogicalKeyboardKey.pageUp:
          skip(-1);
        case LogicalKeyboardKey.keyL:
          panelAt();
        case LogicalKeyboardKey.keyP:
          display(mini ? 'normal' : 'mini');
        case LogicalKeyboardKey.minus:
        case LogicalKeyboardKey.numpadSubtract:
          speed((s.speed - .25).clamp(.5, 3));
        case LogicalKeyboardKey.equal:
        case LogicalKeyboardKey.numpadAdd:
          speed((s.speed + .25).clamp(.5, 3));
        default:
          return KeyEventResult.ignored;
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void hold(bool on) {
    if (s.live || !s.started || holding == on) return;
    tap?.cancel();
    holding = on;
    player.setRate(on ? 2 : s.effectiveSpeed);
    hint(on ? '长按 · 2 ×' : '${s.effectiveSpeed} ×');
  }

  void scrubbingAt(double ms) {
    setState(() {
      scrubbing = true;
      preview = ms.clamp(0, player.state.duration.inMilliseconds).toDouble();
    });
    reveal();
  }

  void scrubEnd({bool cancel = false}) {
    if (!cancel && preview != null) seek(preview!);
    setState(() {
      preview = dragFrom = null;
      scrubbing = false;
    });
    reveal();
  }

  Widget gesture(double width) => Listener(
    onPointerSignal: (e) {
      if (e is PointerScrollEvent && e.scrollDelta.dy != 0) {
        volume(player.state.volume + (e.scrollDelta.dy < 0 ? 4 : -4));
      }
    },
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => click(d.localPosition),
      onLongPressStart: (_) => hold(true),
      onLongPressEnd: (_) => hold(false),
      onLongPressCancel: () => hold(false),
      onHorizontalDragStart: (d) {
        if (mini) {
          window.invokeMethod<void>('moveMini');
          return;
        }
        if (s.onAir || !s.ready) return;
        dragFrom = player.state.position.inMilliseconds.toDouble();
        dragPixels = 0;
      },
      onHorizontalDragUpdate: (d) {
        if (dragFrom == null) return;
        dragPixels += d.delta.dx;
        scrubbingAt(
          dragFrom! +
              dragPixels /
                  width *
                  player.state.duration.inMilliseconds.clamp(0, 180000),
        );
      },
      onHorizontalDragCancel: () => scrubEnd(cancel: true),
      onHorizontalDragEnd: (_) => scrubEnd(),
      onVerticalDragStart: mini
          ? (_) => window.invokeMethod<void>('moveMini')
          : null,
    ),
  );

  _CastTarget? casting;
  Future<void> cast() async {
    await showDialog<void>(context: context, builder: (_) => _CastDialog(this));
    if (mounted) reveal();
  }

  Future<void> saveVideo() async {
    final media = s.selected;
    if (s.local || s.live || !s.started || media == null) {
      hint('请等待视频加载完成');
      return;
    }
    if (player.state.duration <= Duration.zero) {
      hint('仅支持有明确时长的点播视频');
      return;
    }
    final name = '${title(s.widget.video!)} · ${s.ep.name}';
    await showDialog<void>(
      context: context,
      builder: (_) => _SaveDialog(media, name),
    );
    if (mounted) reveal();
  }

  Future<void> share() async {
    final text = shareText(
      s.widget.video!,
      s.ep.name,
      player.state.position.inSeconds,
    );
    if (text.isEmpty) {
      hint('暂无可分享的作品信息');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('分享观看信息'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(text),
              gap,
              label('只分享作品、分集和进度，不包含播放地址或授权信息。', color: grey),
            ],
          ),
        ),
        actions: [
          btn('关闭', () => Navigator.pop(c)),
          btn('复制信息', () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (c.mounted) Navigator.pop(c);
            if (mounted) hint('观看信息已复制');
          }, primary: true),
        ],
      ),
    );
  }

  Future<void> copyLink() async {
    if (!web(s.url.isEmpty ? s.ep.url : s.url)) {
      hint('暂无可复制的播放地址');
      return;
    }
    final link = s.url.isEmpty ? s.ep.url : s.url;
    final uri = Uri.parse(link);
    if ((uri.hasQuery || uri.userInfo.isNotEmpty) &&
        !await confirm(context, '完整地址可能含有个人授权或临时签名，仍要复制到剪贴板？')) {
      return;
    }
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: link));
    hint('播放地址已复制');
  }

  void star() {
    final video = s.widget.video!;
    final fav = box.find('favorites', video) != null;
    try {
      box.record('favorites', video, remove: fav);
      setState(() {});
      hint(fav ? '已取消收藏' : '已加入收藏');
    } catch (e) {
      hint(friendly(e));
    }
  }

  Widget icon(
    IconData symbol,
    String tip,
    VoidCallback? action, {
    bool light = true,
    double size = 21,
  }) => IconButton(
    tooltip: tip,
    onPressed: action,
    style: IconButton.styleFrom(
      minimumSize: const Size(36, 36),
      padding: const EdgeInsets.all(6),
      foregroundColor: light ? Colors.white : ink,
      disabledForegroundColor: light ? Colors.white30 : grey,
      hoverColor: light ? Colors.white12 : null,
    ),
    icon: Icon(symbol, size: size),
  );
  Widget topBar({bool overVideo = false}) {
    final fav = !s.live && box.find('favorites', s.widget.video!) != null;
    return SizedBox(
      height: mini ? 40 : 52,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: mini ? 5 : 12),
        child: Row(
          children: [
            icon(
              mini ? Icons.open_in_full : Icons.arrow_back_rounded,
              mini ? '返回正常窗口' : '返回  Esc',
              back,
              light: overVideo,
            ),
            const SizedBox(width: 8),
            if (s.live && !mini) ...[
              const Icon(Icons.circle, size: 9, color: Colors.redAccent),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: label(
                heading,
                max: 1,
                bold: true,
                size: mini ? 13 : 15,
                color: overVideo ? Colors.white : ink,
              ),
            ),
            if (!mini) ...[
              if (!s.live && !s.local)
                icon(
                  fav ? Icons.bookmark : Icons.bookmark_outline,
                  fav ? '取消收藏' : '加入收藏',
                  star,
                  light: overVideo,
                ),
              if (!s.live && !s.local) ...[
                icon(
                  Icons.download_outlined,
                  '保存当前视频',
                  s.started ? saveVideo : null,
                  light: overVideo,
                ),
                icon(
                  Icons.ios_share_outlined,
                  '分享观看信息',
                  share,
                  light: overVideo,
                ),
              ],
              if (!s.local)
                icon(
                  casting == null ? Icons.cast : Icons.cast_connected,
                  casting == null ? '投到电视' : '投屏控制',
                  cast,
                  light: overVideo,
                ),
              if (!s.local)
                icon(Icons.link_rounded, '复制播放地址', copyLink, light: overVideo),
              icon(
                Icons.open_in_new_rounded,
                '外部播放',
                s.external,
                light: overVideo,
              ),
              icon(
                Icons.minimize_rounded,
                '暂停并最小化  B',
                minimize,
                light: overVideo,
              ),
              icon(
                docked || overlay
                    ? Icons.last_page_rounded
                    : Icons.view_sidebar_outlined,
                docked || overlay ? '收起播放侧栏  L' : '展开播放侧栏  L',
                () => panelAt(),
                light: overVideo,
              ),
            ] else
              icon(
                Icons.close_rounded,
                '结束播放',
                () => Navigator.of(context).pop(),
              ),
          ],
        ),
      ),
    );
  }

  Widget progress(double width) => StreamBuilder<Duration>(
    stream: player.stream.position,
    initialData: player.state.position,
    builder: (c, v) {
      final duration = player.state.duration.inMilliseconds;
      final max = duration <= 0 ? 1.0 : duration.toDouble();
      final ms = (preview ?? (v.data?.inMilliseconds ?? 0).toDouble()).clamp(
        0.0,
        max,
      );
      final buffer = player.state.buffer.inMilliseconds.toDouble().clamp(
        ms,
        max,
      );
      return Row(
        children: [
          Text(
            clockText(ms ~/ 1000),
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(c).copyWith(
                trackHeight: 3.4,
                activeTrackColor: const Color(0xff74dbfa),
                inactiveTrackColor: Colors.white24,
                secondaryActiveTrackColor: Colors.white38,
                thumbColor: Colors.white,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5.5,
                ),
              ),
              child: Slider(
                min: 0,
                max: max,
                value: ms,
                secondaryTrackValue: buffer,
                onChanged: duration <= 0 ? null : scrubbingAt,
                onChangeEnd: (_) => scrubEnd(),
                label: clockText(ms ~/ 1000),
              ),
            ),
          ),
          Text(
            clockText(duration ~/ 1000),
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      );
    },
  );
  Widget toolText(
    String name,
    VoidCallback action, {
    String? tip,
    double? max,
  }) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(32, 34),
      padding: const EdgeInsets.symmetric(horizontal: 7),
    ),
    onPressed: action,
    child: Tooltip(
      message: tip ?? name,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: max ?? 100),
        child: label(name, color: Colors.white, bold: true, max: 1),
      ),
    ),
  );
  Widget toolbar(double width) {
    final small = width < 680;
    final rate = PopupMenuButton<double>(
      tooltip: '播放速度  − / =',
      initialValue: s.speed,
      onSelected: speed,
      itemBuilder: (_) => [
        for (final n in speeds) PopupMenuItem(value: n, child: Text('$n ×')),
      ],
      child: Padding(
        padding: const EdgeInsets.all(9),
        child: label(
          '${s.effectiveSpeed} ×${s.speed == s.effectiveSpeed ? '' : ' 自动'}',
          color: Colors.white,
          bold: true,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        mini ? 8 : 16,
        10,
        mini ? 8 : 16,
        mini ? 2 : 10,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!s.onAir) progress(width),
          Row(
            children: [
              icon(
                player.state.playing
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                '播放 / 暂停  Space',
                toggle,
                size: 28,
              ),
              if (!mini) ...[
                if (!s.live)
                  icon(
                    Icons.skip_next_rounded,
                    '下一集  N',
                    s.adjacent(1) == null ? null : () => skip(1),
                  ),
                if (s.live)
                  label(s.onAir ? '直播' : '回看', color: Colors.white, bold: true),
              ],
              StreamBuilder<double>(
                stream: player.stream.volume,
                initialData: player.state.volume,
                builder: (c, snapshot) {
                  final vol = snapshot.data ?? 0;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      icon(
                        vol > 0
                            ? Icons.volume_up_outlined
                            : Icons.volume_off_outlined,
                        '静音  M',
                        mute,
                      ),
                      if (!small)
                        SizedBox(
                          width: 88,
                          child: SliderTheme(
                            data: SliderTheme.of(c).copyWith(
                              trackHeight: 2,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 9,
                              ),
                            ),
                            child: Slider(
                              activeColor: Colors.white,
                              inactiveColor: Colors.white30,
                              value: vol.clamp(0, 100),
                              max: 100,
                              onChanged: volume,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const Spacer(),
              if (!mini) ...[
                if (!small)
                  toolText(
                    s.routeLabel(s.line),
                    () => panelAt(1),
                    tip: '切换线路',
                    max: (width * .17).clamp(85, 185),
                  ),
                if (!small)
                  icon(
                    textTracks.enabled
                        ? Icons.subtitles_rounded
                        : Icons.subtitles_outlined,
                    '显示或匹配弹幕  D',
                    textTracks.toggle,
                  ),
                if (!s.live) rate,
                toolText(
                  s.live ? '频道' : '选集',
                  () => panelAt(0),
                  tip: s.live ? '选择频道' : '选集',
                ),
                icon(Icons.tune_rounded, '播放设置', () => panelAt(2)),
                if (!small) icon(Icons.aspect_ratio_rounded, '显示比例  Z', zoom),
              ],
              icon(
                mini
                    ? Icons.picture_in_picture_alt
                    : Icons.picture_in_picture_outlined,
                mini ? '还原窗口  P' : '置顶小窗  P',
                () => display(mini ? 'normal' : 'mini'),
              ),
              icon(
                full ? Icons.fullscreen_exit : Icons.fullscreen_rounded,
                '全屏  F',
                fullscreen,
                size: 26,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget status() {
    if (s.error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!mini)
                const Icon(
                  Icons.signal_wifi_connected_no_internet_4_rounded,
                  color: Colors.white60,
                  size: 31,
                ),
              const SizedBox(height: 10),
              label(s.error, max: 2, color: Colors.white, size: 14),
              const SizedBox(height: 9),
              flow([
                btn(
                  '重试',
                  () => s.open(s.line, s.index, resume: s.resumeTarget),
                  primary: true,
                ),
                if (!mini && s.routes.length > 1)
                  toolText('选择线路', () => panelAt(1)),
                if (s.pinned) toolText('恢复自动', () => s.switchLine(-1)),
              ]),
            ],
          ),
        ),
      );
    }
    if (!s.opening && (s.userPaused || !player.state.buffering)) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 13),
            label(
              s.opening ? s.status : '正在缓冲…',
              color: Colors.white70,
              max: 1,
            ),
          ],
        ),
      ),
    );
  }

  Widget strip(bool top, Widget child, bool show) {
    return Align(
      alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
      child: IgnorePointer(
        ignoring: !show,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: show ? 1 : 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                end: top ? Alignment.bottomCenter : Alignment.topCenter,
                colors: const [
                  Color(0xe0000000),
                  Color(0x85000000),
                  Colors.transparent,
                ],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget videoArea(bool transient) => LayoutBuilder(
    builder: (c, b) {
      final show =
          !transient &&
          (visible || !player.state.playing || s.error.isNotEmpty || scrubbing);
      return MouseRegion(
        onHover: (_) => reveal(),
        onEnter: (_) => reveal(),
        cursor: show || transient ? MouseCursor.defer : SystemMouseCursors.none,
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Video(
                controller: s.controller,
                controls: null,
                fit: fit,
                pauseUponEnteringBackgroundMode: false,
              ),
              if (s.started && player.state.width == null)
                const Center(
                  child: Icon(
                    Icons.graphic_eq_rounded,
                    size: 58,
                    color: Colors.white54,
                  ),
                ),
              if (s.adjusting || s.error.isNotEmpty)
                const ColoredBox(color: Colors.black),
              if (!mini &&
                  s.started &&
                  textTracks.enabled &&
                  textTracks.shown.isNotEmpty)
                _BulletLayer(player, textTracks.shown, textTracks.prefs),
              gesture(b.maxWidth),
              if (!transient) status(),
              if (message.isNotEmpty || preview != null)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xaa000000),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 20,
                      ),
                      child: label(
                        preview == null ? message : clockText(preview! ~/ 1000),
                        color: Colors.white,
                        size: 17,
                        max: 1,
                        bold: true,
                      ),
                    ),
                  ),
                ),
              if (mode != _Mode.normal)
                strip(true, topBar(overVideo: true), show),
              strip(false, toolbar(b.maxWidth), show),
            ],
          ),
        ),
      );
    },
  );

  Widget episodePanel() {
    if (s.live) return livePanel();
    final eps = s.current.episodes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
          child: Row(
            children: [
              Expanded(child: label(s.routeLabel(s.line), bold: true, max: 1)),
              label('${eps.length} 集', color: grey, size: 12),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            controller: dockScroll,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisExtent: 38,
              mainAxisSpacing: 8,
              crossAxisSpacing: 7,
            ),
            itemCount: eps.length,
            itemBuilder: (c, i) => Tooltip(
              message: eps[i].name,
              child: TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: i == s.index ? pale : subtle,
                  foregroundColor: i == s.index ? blue : ink,
                  padding: const EdgeInsets.all(4),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () => selectEpisode(i),
                child: Text(
                  eps[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: i == s.index
                        ? FontWeight.w700
                        : FontWeight.normal,
                  ),
                ),
              ),
            ),
          ),
        ),
        Divider(color: edge, height: 1),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              btn('上一集', s.adjacent(-1) == null ? null : () => skip(-1)),
              btn('下一集', s.adjacent(1) == null ? null : () => skip(1)),
            ],
          ),
        ),
      ],
    );
  }

  void selectEpisode(int i) {
    if (overlay) closeOverlay();
    if (i != s.index || s.error.isNotEmpty) s.open(s.line, i);
    focus.requestFocus();
  }

  Widget livePanel() => s.tuner == null
      ? routePanel()
      : _ChannelPanel(s, () => overlay ? closeOverlay() : focus.requestFocus());
  Widget routePanel() => ListView(
    padding: const EdgeInsets.fromLTRB(8, 6, 8, 18),
    children: [
      ListTile(
        dense: true,
        leading: Icon(
          s.pinned ? Icons.lock_outline : Icons.auto_awesome_outlined,
          color: blue,
        ),
        title: label(s.pinned ? '恢复自动选线' : '正在自动选线', bold: true),
        subtitle: label(
          s.pinned
              ? '当前线路已锁定'
              : s.live
              ? '失败时自动切换'
              : '找不到同一集时保留现场',
          size: 12,
          color: grey,
        ),
        onTap: () => s.switchLine(-1),
      ),
      Divider(color: edge),
      for (final (i, r) in s.routes.indexed)
        Builder(
          builder: (c) {
            final match = s.live || exactEpisode(r.episodes, s.ep.name) != null;
            final stats = routeMemory.stats(s.routeId(i));
            final info = [
              if (!match) '缺少对应剧集',
              if (!s.live) '${r.episodes.length} 集',
              if (stats?.latency != null) '起播 ${stats!.latency} ms',
              if ((stats?.failures ?? 0) > 0) '失败 ${stats!.failures} 次',
              if ((stats?.stalls ?? 0) > 0) '卡顿 ${stats!.stalls} 次',
            ].join(' · ');
            return ListTile(
              selected: i == s.line,
              selectedTileColor: pale,
              enabled: match,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
              title: label(
                s.routeLabel(i),
                color: i == s.line
                    ? blue
                    : match
                    ? ink
                    : grey,
                bold: i == s.line,
                max: 2,
              ),
              subtitle: info.isEmpty
                  ? null
                  : label(info, size: 11, color: grey, max: 2),
              trailing: i == s.line
                  ? Icon(
                      s.pinned ? Icons.lock_outline : Icons.play_arrow_rounded,
                      color: blue,
                      size: 19,
                    )
                  : null,
              onTap: () {
                s.switchLine(i);
                if (overlay) closeOverlay();
              },
            );
          },
        ),
      if (!s.live && !s.local && s.parsers.isNotEmpty) ...[
        Divider(color: edge),
        ListTile(title: label('解析与转发', bold: true)),
        for (int i = -1; i < s.parsers.length; i++)
          ListTile(
            selected: i == -1 ? s.parser == null : s.parser == s.parsers[i],
            title: label(
              i < 0
                  ? '自动 / 直连'
                  : str(s.parsers[i]['name']).isEmpty
                  ? '接口 ${i + 1}'
                  : s.parsers[i]['name'],
              max: 1,
            ),
            subtitle: i < 0
                ? null
                : label(
                    '${mediaProxy(s.parsers[i]) ? "媒体转发" : "解析"} · ${Uri.tryParse(str(s.parsers[i]['url']))?.host ?? ""}',
                    max: 1,
                    color: grey,
                    size: 12,
                  ),
            onTap: () => s.selectParser(i),
          ),
      ],
    ],
  );
  Widget setting(
    String name,
    IconData iconData,
    VoidCallback run, {
    String? info,
  }) => ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 9),
    leading: Icon(iconData, size: 19, color: grey),
    title: label(name, max: 2),
    subtitle: info == null ? null : label(info, max: 2, size: 12, color: grey),
    onTap: run,
  );
  Widget playerSettings() {
    final state = player.state;
    return ListView(
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 18),
      children: [
        if (!s.live)
          setting(
            '从头播放',
            Icons.replay_rounded,
            () => s.open(s.line, s.index, restart: true),
          ),
        setting(
          '画面比例',
          Icons.aspect_ratio_rounded,
          zoom,
          info: 'Z · 完整显示 / 裁切铺满 / 拉伸',
        ),
        if (state.tracks.video.any((e) => e.id != 'no' && e.id != 'auto'))
          ExpansionTile(
            dense: true,
            title: label(
              '清晰度 · ${state.width ?? '–'} × ${state.height ?? '–'}',
              max: 1,
            ),
            children: [
              for (final t in state.tracks.video.where((t) => t.id != 'no'))
                ListTile(
                  selected: state.track.video == t,
                  dense: true,
                  title: label(
                    t.id == 'auto'
                        ? '自动选择'
                        : '${t.w ?? '?'} × ${t.h ?? '?'}   ${t.codec ?? ''}',
                    max: 1,
                  ),
                  onTap: () => player.setVideoTrack(t),
                ),
            ],
          ),
        ExpansionTile(
          dense: true,
          title: label('音轨'),
          children: [
            for (final t in state.tracks.audio)
              ListTile(
                dense: true,
                selected: state.track.audio == t,
                title: label(
                  t.id == 'auto'
                      ? '自动选择'
                      : t.id == 'no'
                      ? '关闭音频'
                      : [
                          t.title ?? '音轨 ${t.id}',
                          t.language,
                          t.codec,
                        ].map(str).where((e) => e.isNotEmpty).join(' · '),
                  max: 2,
                ),
                onTap: () => player.setAudioTrack(t),
              ),
          ],
        ),
        if (s.variants.isNotEmpty)
          ExpansionTile(
            dense: true,
            title: label('播放线路画质', bold: true),
            children: [
              for (final e in s.variants.entries)
                ListTile(
                  title: label(e.key, max: 1),
                  selected: s.selected == e.value,
                  onTap: () => s.chooseQuality(e.key),
                ),
            ],
          )
        else if (s.url.toLowerCase().contains('.m3u8'))
          setting(
            s.readingQuality ? '正在读取画质…' : '读取可用画质',
            Icons.high_quality_outlined,
            s.readQuality,
          ),
        textTracks.subtitles(),
        if (!s.local)
          setting(
            casting == null ? '投到电视' : '投屏控制',
            casting == null ? Icons.cast : Icons.cast_connected,
            cast,
          ),
        setting('外部播放', Icons.open_in_new_rounded, s.external),
        if (!s.local) setting('复制播放地址', Icons.link_rounded, copyLink),
        if (!s.live && !s.local) ...[
          setting('分享观看信息', Icons.ios_share_rounded, share),
          setting('保存当前视频', Icons.file_download_outlined, saveVideo),
          setting(
            '查看保存进度',
            Icons.download_done_rounded,
            () => openDownloads(context, inPlayer: true),
          ),
        ],
        Divider(color: edge),
        Padding(
          padding: const EdgeInsets.all(10),
          child: label(
            'Space / K    播放或暂停\n← / →    快退或快进 5 秒\nShift + ← / →    跳转 30 秒\n↑ / ↓    音量     M    静音\n− / =    倍速     N    下一集\nL    侧栏     F    全屏\nP    小窗     B    暂停并最小化\nEsc    收起面板或返回',
            color: grey,
            size: 12,
          ),
        ),
      ],
    );
  }

  Widget drawer() {
    final tabs = [s.live ? '频道' : '选集', '线路', '设置', '弹幕'];
    return Material(
      color: surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 6, 6),
            child: Row(
              children: [
                for (final (i, name) in tabs.indexed)
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(40, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        foregroundColor: i == tabIndex ? blue : grey,
                        backgroundColor: i == tabIndex ? pale : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => panelAt(i),
                      child: Text(name, style: const TextStyle(fontSize: 13)),
                    ),
                  ),
                if (overlay)
                  icon(Icons.close, '关闭侧栏', closeOverlay, light: false),
              ],
            ),
          ),
          Divider(color: edge, height: 1),
          Expanded(
            child: switch (tabIndex) {
              0 => episodePanel(),
              1 => routePanel(),
              3 => textTracks.bullets(),
              _ => playerSettings(),
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final transient = overlay && !canDock && !mini;
    return Focus(
      focusNode: focus,
      autofocus: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            SizedBox(
              height: mode == _Mode.normal ? 52 : 0,
              child: mode == _Mode.normal
                  ? ColoredBox(color: surface, child: topBar())
                  : null,
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        videoArea(transient),
                        if (transient) ...[
                          GestureDetector(
                            onTap: closeOverlay,
                            child: const ColoredBox(color: Colors.black26),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: SizedBox(width: 310, child: drawer()),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (docked) SizedBox(width: 306, child: drawer()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
