part of 'main.dart';

String clockText(dynamic seconds) {
  final n = int.tryParse(str(seconds)) ?? 0;
  String two(int x) => x.toString().padLeft(2, '0');
  return [
    if (n >= 3600) two(n ~/ 3600),
    two(n ~/ 60 % 60),
    two(n % 60),
  ].join(':');
}

String progressText(J v) {
  final pos = clockText(v['position']);
  return [
    v['episode'],
    if ((v['position'] ?? 0) > 0) pos,
  ].map(str).where((s) => s.isNotEmpty).join(' · ');
}

class PosterCard extends StatefulWidget {
  final J video;
  final VoidCallback? remove;
  final VoidCallback? open;
  final int? rank;
  const PosterCard(this.video, {super.key, this.remove, this.open, this.rank});
  @override
  State<PosterCard> createState() => _PosterCard();
}

class _PosterCard extends State<PosterCard> {
  bool hover = false, focused = false;
  @override
  Widget build(BuildContext context) {
    final v = widget.video;
    final count = maps(
      v['alternates'],
    ).map((a) => a['site']['uid']).toSet().length;
    final rating = double.tryParse(str(v['vod_score'])) ?? 0;
    final ratio = v['ratio'] as num?;
    final remarks = ratio == null ? str(v['vod_remarks']) : progressText(v);
    final subtitle = [
      str(v['vod_year']),
      str(v['type_name']),
      str(v['site']['name']),
    ].where((s) => s.isNotEmpty).join(' · ');
    final active = hover || focused;
    return InkWell(
      onHover: (b) => setState(() => hover = b),
      onFocusChange: (b) => setState(() => focused = b),
      onTap: widget.open ?? () => detail(context, v),
      borderRadius: BorderRadius.circular(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (v['folder'] == true)
                    ColoredBox(
                      color: pale,
                      child: Center(
                        child: Icon(
                          Icons.folder_rounded,
                          color: blue,
                          size: 62,
                        ),
                      ),
                    )
                  else
                    AnimatedScale(
                      scale: active ? 1.045 : 1,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      child: poster(v),
                    ),
                  if (remarks.isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(9, 26, 9, 9),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Color(0xd8000000)],
                          ),
                        ),
                        child: label(
                          remarks,
                          size: 12,
                          color: Colors.white,
                          bold: true,
                          max: 1,
                        ),
                      ),
                    ),
                  if (ratio != null)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(
                        minHeight: 4,
                        value: ratio.toDouble().clamp(0, 1),
                      ),
                    ),
                  if (widget.rank == null && count > 1)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xd519263f),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        child: label(
                          '$count 个源',
                          size: 11,
                          color: Colors.white,
                          bold: true,
                        ),
                      ),
                    ),
                  IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: active ? 1 : 0,
                      duration: const Duration(milliseconds: 140),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x28000000),
                          border: Border.all(color: blue, width: 2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.play_circle_fill_rounded,
                            size: 44,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.remove != null)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: IconButton.filled(
                        tooltip: '移除',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black54,
                          minimumSize: const Size.square(29),
                        ),
                        onPressed: widget.remove,
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              if (widget.rank case final rank?) ...[
                Semantics(
                  label: '第 $rank 名',
                  excludeSemantics: true,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 23),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: rank <= 3
                          ? (night
                                ? const Color(0xfff1c07a)
                                : const Color(0xff925206))
                          : subtle,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: label(
                      rank.toString().padLeft(2, '0'),
                      color: rank <= 3
                          ? (night ? const Color(0xff312311) : Colors.white)
                          : grey,
                      bold: true,
                      size: 11,
                      max: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Tooltip(
                  message: title(v),
                  waitDuration: const Duration(milliseconds: 600),
                  child: label(
                    title(v),
                    bold: true,
                    size: 14,
                    max: 1,
                    color: active ? blue : ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: label(
                  subtitle.isEmpty ? remarks : subtitle,
                  color: grey,
                  max: 1,
                  size: 12,
                ),
              ),
              if (rating > 0 && rating <= 10) ...[
                const SizedBox(width: 4),
                label(
                  '★ ${rating.toStringAsFixed(1)}',
                  color: amber,
                  bold: true,
                  size: 12,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Use a single viewport for filters, rows of posters and pagination.
class _VideoGrid extends StatelessWidget {
  final List<J> videos;
  final void Function(J)? remove;
  final void Function(J)? open;
  final bool ranked;
  const _VideoGrid(this.videos, {this.remove, this.open, this.ranked = false});
  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, c) {
      final compact = open != null && MediaQuery.sizeOf(context).height < 570;
      final cols = ((c.crossAxisExtent + 16) / (compact ? 142 : 173))
          .round()
          .clamp(2, 18);
      final width = (c.crossAxisExtent - (cols - 1) * 16) / cols;
      return SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisSpacing: 22,
          crossAxisSpacing: 16,
          mainAxisExtent:
              width * 1.47 +
              13 +
              MediaQuery.textScalerOf(context).scale(26) * 1.5,
        ),
        itemCount: videos.length,
        itemBuilder: (c, i) => PosterCard(
          videos[i],
          key: ValueKey('$i-${uid(videos[i])}'),
          remove: remove == null ? null : () => remove!(videos[i]),
          open: open == null ? null : () => open!(videos[i]),
          rank: ranked ? i + 1 : null,
        ),
      );
    },
  );
}

Widget grid(List<J> videos, {void Function(J)? remove}) =>
    videos.isEmpty ? empty('暂无内容') : _VideoGrid(videos, remove: remove);

Widget page(List<Widget> children, {ScrollController? controller, Key? key}) {
  final pos = children.indexWhere((e) => e is _VideoGrid);
  if (pos < 0) {
    return ListView(
      key: key,
      controller: controller,
      padding: const EdgeInsets.all(24),
      children: children,
    );
  }
  return CustomScrollView(
    key: key,
    controller: controller,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.all(24).copyWith(bottom: 0),
        sliver: SliverList.list(children: children.sublist(0, pos)),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        sliver: children[pos],
      ),
      SliverPadding(
        padding: const EdgeInsets.all(24).copyWith(top: 0),
        sliver: SliverList.list(children: children.sublist(pos + 1)),
      ),
    ],
  );
}
