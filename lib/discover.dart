part of 'main.dart';

String backdropFor(J item) {
  for (final key in ['vod_pic_slide', 'vod_pic_thumb', 'backdrop', 'banner']) {
    final url = absolute(str(item['site']?['api']), item[key]);
    if (web(url) && url != str(item['vod_pic'])) return url;
  }
  return '';
}

Widget titleArt(String text, {double size = 32, Color? color, int lines = 2}) =>
    Text(
      text,
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: displayFont,
        fontFamilyFallback: const ['Microsoft YaHei UI'],
        fontSize: size,
        fontWeight: FontWeight.w800,
        height: 1.23,
        letterSpacing: 1.2,
        color: color ?? ink,
      ),
    );

/// Use a separate widescreen asset only when supplied by the site. A portrait
/// poster stays intact, with a very low resolution colour wash behind it.
class _Atmosphere extends StatelessWidget {
  final J item;
  final bool detail;
  const _Atmosphere(this.item, {this.detail = false});
  @override
  Widget build(BuildContext context) {
    final wide = backdropFor(item);
    final url = wide.isEmpty ? str(item['vod_pic']) : wide;
    final base = detail ? surface : const Color(0xff102331);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: base),
        if (web(url))
          Image.network(
            url,
            headers: box.headers(url),
            fit: BoxFit.cover,
            alignment: Alignment.centerRight,
            cacheWidth: wide.isEmpty ? 12 : 1440,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                base.withValues(alpha: .99),
                base.withValues(alpha: detail ? 0.92 : .76),
                base.withValues(
                  alpha: detail
                      ? 0.80
                      : wide.isEmpty
                      ? 0.30
                      : .04,
                ),
              ],
              stops: const [0, .41, 1],
            ),
          ),
        ),
        if (!detail)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x17091420),
                  Color(0x00091420),
                  Color(0x66091420),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Spotlight extends StatefulWidget {
  final List<J> rows;
  final bool visible;
  const _Spotlight(this.rows, {required this.visible});
  @override
  State<_Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<_Spotlight> {
  final picks = <J>[];
  int current = 0;
  bool hover = false, focus = false;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    for (final row in widget.rows.take(3)) {
      if (!mounted) return;
      try {
        final feed = await box.fetch(row['site'], t: str(row['typeId']));
        if (!mounted) return;
        final known = <String>{};
        for (final item in maps(feed['list'])) {
          if (item['folder'] == true ||
              extraClip(item) ||
              !web(str(item['vod_pic'])) ||
              !known.add(normalized(item))) {
            continue;
          }
          picks.add(item);
          if (picks.length == 6) break;
        }
        if (picks.isNotEmpty) break;
      } catch (_) {
        // Individual shelves own their retry and error UI.
      }
    }
    if (!mounted || picks.isEmpty) return;
    setState(() {});
    if (picks.length > 1) {
      timer = Timer.periodic(const Duration(seconds: 9), (_) {
        if (!mounted ||
            !widget.visible ||
            hover ||
            focus ||
            MediaQuery.disableAnimationsOf(context) ||
            ModalRoute.of(context)?.isCurrent != true ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          return;
        }
        rotate(1);
      });
    }
  }

  void rotate(int delta) =>
      setState(() => current = (current + delta) % picks.length);
  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (picks.isEmpty) return const SizedBox.shrink();
    final v = picks[current];
    final score = double.tryParse(str(v['vod_score'])) ?? 0;
    final info = [
      v['vod_year'],
      v['type_name'],
      v['vod_area'],
      v['vod_remarks'],
    ].map(str).where((s) => s.isNotEmpty).toSet().join('   ·   ');
    final description = clean(v['vod_content']);
    final cast = str(v['vod_actor']);
    final fav = box.find('favorites', v) != null;
    final portrait = backdropFor(v).isEmpty;
    void star() {
      try {
        box.record('favorites', v, remove: fav);
        context.findAncestorStateOfType<_Shell>()?.updateLibrary();
        setState(() {});
        toast(fav ? '已取消收藏' : '已添加到收藏');
      } catch (e) {
        toast(friendly(e));
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: LayoutBuilder(
        builder: (c, b) {
          final small = b.maxWidth < 800;
          final h = (b.maxWidth * .31).clamp(245.0, 344.0);
          final inset = small ? 22.0 : 34.0;
          return MouseRegion(
            onEnter: (_) => hover = true,
            onExit: (_) => hover = false,
            child: Focus(
              onFocusChange: (f) => focus = f,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(
                  height: h,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 430),
                        child: SizedBox.expand(
                          key: ValueKey(uid(v)),
                          child: _Atmosphere(v),
                        ),
                      ),
                      if (portrait)
                        Positioned(
                          top: 18,
                          bottom: 18,
                          right: b.maxWidth * .095,
                          child: AspectRatio(
                            aspectRatio: 2 / 3,
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black38,
                                    offset: Offset(0, 8),
                                    blurRadius: 26,
                                  ),
                                ],
                              ),
                              child: InkWell(
                                onTap: () => detail(context, v),
                                child: poster(v),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        left: inset,
                        top: inset,
                        bottom: inset,
                        width: b.maxWidth * .56,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.local_movies_outlined,
                                  color: Color(0xff9de4ee),
                                  size: 16,
                                ),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: label(
                                    str(v['site']['name']),
                                    color: const Color(0xffb9f0fb),
                                    max: 1,
                                    bold: true,
                                  ),
                                ),
                                if (score > 0 && score <= 10) ...[
                                  gap,
                                  label(
                                    '★ ${score.toStringAsFixed(1)}',
                                    color: const Color(0xffffce7b),
                                    bold: true,
                                    size: 14,
                                  ),
                                ],
                              ],
                            ),
                            const Spacer(),
                            Flexible(
                              flex: 5,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: titleArt(
                                  title(v),
                                  size: small ? 31 : 40,
                                  color: Colors.white,
                                  lines: small ? 1 : 2,
                                ),
                              ),
                            ),
                            if (info.isNotEmpty)
                              label(
                                info,
                                max: 1,
                                size: 13,
                                color: const Color(0xffdeebef),
                              ),
                            if (!small &&
                                (description.isNotEmpty ||
                                    cast.isNotEmpty)) ...[
                              const SizedBox(height: 10),
                              label(
                                description.isNotEmpty ? description : cast,
                                max: 2,
                                color: Colors.white70,
                                size: 14,
                              ),
                            ],
                            const Spacer(),
                            Row(
                              children: [
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(116, 40),
                                    backgroundColor: const Color(0xffb9f2ff),
                                    foregroundColor: const Color(0xff102735),
                                  ),
                                  onPressed: () => detail(context, v),
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: const Text('查看详情'),
                                ),
                                const SizedBox(width: 10),
                                IconButton.filledTonal(
                                  tooltip: fav ? '取消收藏' : '加入收藏',
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white12,
                                    foregroundColor: Colors.white,
                                  ),
                                  onPressed: star,
                                  icon: Icon(
                                    fav
                                        ? Icons.bookmark_rounded
                                        : Icons.bookmark_add_outlined,
                                    size: 21,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (picks.length > 1)
                        Positioned(
                          right: 9,
                          top: 0,
                          bottom: 0,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (final d in [-1, 1])
                                IconButton(
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.black26,
                                    foregroundColor: Colors.white,
                                  ),
                                  tooltip: d < 0 ? '上一部' : '下一部',
                                  onPressed: () => rotate(d),
                                  icon: Icon(
                                    d < 0
                                        ? Icons.chevron_left
                                        : Icons.chevron_right,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (picks.length > 1)
                        Positioned(
                          bottom: 12,
                          left: inset,
                          child: Row(
                            children: [
                              for (int i = 0; i < picks.length; i++)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  margin: const EdgeInsets.only(right: 5),
                                  height: 3,
                                  width: i == current ? 21 : 7,
                                  decoration: BoxDecoration(
                                    color: i == current
                                        ? const Color(0xffb9f2ff)
                                        : Colors.white38,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

Widget _castRow(String actors, ValueChanged<String> search) {
  final names = actors
      .split(RegExp(r'[,，/、;；|]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty && s != '未知')
      .toSet()
      .take(24)
      .toList();
  if (names.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: SizedBox(
      height: 48,
      child: ListView.separated(
        primary: false,
        scrollDirection: Axis.horizontal,
        itemCount: names.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final name = names[i];
          return Tooltip(
            message: '搜索 $name',
            child: Material(
              color: surface,
              borderRadius: BorderRadius.circular(24),
              child: InkWell(
                onTap: () => search(name),
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(7, 4, 16, 4),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 17,
                        backgroundColor: pale,
                        child: label(
                          name.characters.first,
                          color: blue,
                          bold: true,
                        ),
                      ),
                      const SizedBox(width: 9),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 158),
                        child: label(name, bold: true, max: 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
