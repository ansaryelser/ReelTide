part of 'main.dart';

/// The media clock anchors the animation. Only the transparent overlay repaints;
/// progress, seek, pause and buffering events re-anchor interpolation.
class _BulletLayer extends StatefulWidget {
  final Player player;
  final List<Bullet> entries;
  final BulletPreferences prefs;
  const _BulletLayer(this.player, this.entries, this.prefs);
  @override
  State<_BulletLayer> createState() => _BulletLayerState();
}

class _BulletLayerState extends State<_BulletLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker ticker;
  final current = ValueNotifier<int>(0);
  final stopwatch = Stopwatch();
  final subscriptions = <StreamSubscription>[];
  final layout = _BulletLayout();
  int start = 0;
  @override
  void initState() {
    super.initState();
    ticker = createTicker((_) {
      final state = widget.player.state;
      current.value =
          start + (stopwatch.elapsedMilliseconds * state.rate).round();
    });
    for (final stream in [
      widget.player.stream.position,
      widget.player.stream.playing,
      widget.player.stream.buffering,
      widget.player.stream.rate,
    ]) {
      subscriptions.add(
        stream.listen((_) {
          if (mounted) sync();
        }),
      );
    }
    sync();
  }

  void sync() {
    final state = widget.player.state;
    current.value = start = state.position.inMilliseconds;
    stopwatch.reset();
    if (state.playing && !state.buffering && !state.completed) {
      stopwatch.start();
      if (!ticker.isActive) ticker.start();
    } else {
      stopwatch.stop();
      if (ticker.isActive) ticker.stop();
    }
  }

  @override
  void dispose() {
    for (final sub in subscriptions) {
      sub.cancel();
    }
    ticker.dispose();
    current.dispose();
    layout.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _BulletPainter(current, layout, widget.entries, widget.prefs),
      ),
    ),
  );
}

typedef _Cue = ({Bullet bullet, int lane, int lifespan});

class _BulletLayout {
  final cache = <Bullet, TextPainter>{};
  final schedule = <_Cue>[];
  Size? viewport;
  List<Bullet>? items;
  BulletPreferences? style;
  double velocity = 0, lineHeight = 0;
  int lookback = 0;
  void clear() {
    for (final painter in cache.values) {
      painter.dispose();
    }
    cache.clear();
    schedule.clear();
  }

  void prepare(Size size, List<Bullet> entries, BulletPreferences prefs) {
    if (viewport == size && items == entries && style == prefs) return;
    clear();
    viewport = size;
    items = entries;
    style = prefs;
    lineHeight = prefs.size * 1.34 + 5;
    velocity = (size.width + 180) / (prefs.seconds * 1000);
    final lanes = ((size.height * prefs.region - 16) / lineHeight)
        .floor()
        .clamp(1, 48);
    final free = List.filled(lanes, 0);
    final fixed = List.filled(lanes, 0);
    lookback = 5000;
    for (final b in entries) {
      if (!prefs.allows(b)) continue;
      final moving = b.style == BulletStyle.scroll;
      final width = (prefs.size * b.text.length).clamp(15, size.width * 1.2);
      final life = moving ? ((size.width + width) / velocity).ceil() : 4000;
      for (int i = 0; i < lanes; i++) {
        final lane = b.style == BulletStyle.bottom ? lanes - i - 1 : i;
        if ((moving ? free : fixed)[lane] > b.time) continue;
        free[lane] =
            b.time + (moving ? ((width + 22) / velocity).ceil() : life);
        fixed[lane] = b.time + life;
        if (life > lookback) lookback = life;
        schedule.add((bullet: b, lane: lane, lifespan: life));
        break;
      }
    }
  }

  TextPainter textFor(Bullet b) {
    final cached = cache[b];
    if (cached != null) return cached;
    if (cache.length >= 200) cache.remove(cache.keys.first)?.dispose();
    final prefs = style!;
    final color = switch (prefs.palette) {
      '纯白' => Colors.white,
      '彩色' => HSVColor.fromAHSV(
        1,
        (b.text.hashCode % 360).toDouble(),
        .45,
        1,
      ).toColor(),
      _ => Color(0xff000000 | b.color),
    };
    return cache[b] =
        TextPainter(
          text: TextSpan(
            text: b.text,
            style: TextStyle(
              fontFamily: 'Microsoft YaHei UI',
              fontSize: prefs.size,
              fontWeight: FontWeight.w600,
              height: 1.18,
              color: color.withValues(alpha: prefs.opacity),
              shadows: [
                Shadow(
                  color: Colors.black.withValues(alpha: .86 * prefs.opacity),
                  offset: const Offset(1, 1),
                  blurRadius: 2.5,
                ),
              ],
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(
          maxWidth:
              viewport!.width * (b.style == BulletStyle.scroll ? 1.2 : .96),
        );
  }
}

class _BulletPainter extends CustomPainter {
  final ValueNotifier<int> time;
  final _BulletLayout layout;
  final List<Bullet> entries;
  final BulletPreferences prefs;
  _BulletPainter(this.time, this.layout, this.entries, this.prefs)
    : super(repaint: time);
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    layout.prepare(size, entries, prefs);
    final now = time.value - prefs.delay;
    final cues = layout.schedule;
    int lo = 0, hi = cues.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (cues[mid].bullet.time < now - layout.lookback) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (int i = lo; i < cues.length; i++) {
      final cue = cues[i];
      final age = now - cue.bullet.time;
      if (age < 0) break;
      if (age >= cue.lifespan) continue;
      final text = layout.textFor(cue.bullet);
      final x = cue.bullet.style == BulletStyle.scroll
          ? size.width - age * layout.velocity
          : (size.width - text.width) / 2;
      if (x + text.width > 0) {
        text.paint(canvas, Offset(x, 10 + cue.lane * layout.lineHeight));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BulletPainter old) =>
      old.entries != entries || old.prefs != prefs || old.time != time;
}
