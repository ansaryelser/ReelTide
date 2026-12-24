part of 'main.dart';

class _QueryField extends StatefulWidget {
  final TextEditingController input;
  final FocusNode focus;
  final ValueChanged<String> submit;
  final VoidCallback clear;
  final List<String> recent;
  const _QueryField({
    required this.input,
    required this.focus,
    required this.submit,
    required this.clear,
    required this.recent,
  });
  @override
  State<_QueryField> createState() => _QueryFieldState();
}

class _QueryFieldState extends State<_QueryField> {
  final popup = OverlayPortalController();
  final anchor = LayerLink();
  List<String> options = [];
  int selected = -1;
  Timer? typing;
  @override
  void initState() {
    super.initState();
    widget.focus.addListener(focus);
    widget.input.addListener(update);
    FocusManager.instance.addEarlyKeyEventHandler(keyHandler);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(keyHandler);
    widget.focus.removeListener(focus);
    widget.input.removeListener(update);
    typing?.cancel();
    super.dispose();
  }

  void focus() {
    if (!widget.focus.hasFocus) {
      hide();
    } else {
      update();
    }
  }

  void hide() {
    typing?.cancel();
    if (popup.isShowing) popup.hide();
    selected = -1;
  }

  void update() {
    typing?.cancel();
    final text = widget.input.text.trim();
    if (!widget.focus.hasFocus || text.isEmpty) {
      hide();
      return;
    }
    typing = Timer(const Duration(milliseconds: 115), () {
      if (!mounted ||
          !widget.focus.hasFocus ||
          widget.input.text.trim() != text) {
        return;
      }
      final entries = titleIndex.suggestions(text, [
        ...widget.recent,
        ...box.titles(),
      ]);
      if (entries.isEmpty || entries.length == 1 && entries.single == text) {
        hide();
        return;
      }
      setState(() {
        options = entries;
        selected = -1;
      });
      popup.show();
    });
  }

  void run(String v) {
    hide();
    widget.submit(v);
  }

  KeyEventResult keyHandler(KeyEvent e) {
    if (!mounted ||
        !widget.focus.hasFocus ||
        !widget.input.value.composing.isCollapsed ||
        e is KeyUpEvent ||
        !popup.isShowing) {
      return KeyEventResult.ignored;
    }
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      hide();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      setState(
        () => selected = key == LogicalKeyboardKey.arrowDown
            ? (selected + 1) % options.length
            : (selected < 1 ? options.length - 1 : selected - 1),
      );
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        selected >= 0) {
      run(options[selected]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) => OverlayPortal(
      controller: popup,
      overlayChildBuilder: (_) => Positioned(
        left: 0,
        top: 0,
        width: b.maxWidth,
        child: CompositedTransformFollower(
          link: anchor,
          showWhenUnlinked: false,
          targetAnchor: Alignment.bottomLeft,
          offset: const Offset(0, 6),
          child: TextFieldTapRegion(
            child: Material(
              elevation: 8,
              color: surface,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 5),
                    child: label('本地片名建议', color: grey, size: 12),
                  ),
                  for (final (i, name) in options.indexed)
                    InkWell(
                      onTap: () => run(name),
                      child: Container(
                        height: 39,
                        color: selected == i ? pale : null,
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        child: Row(
                          children: [
                            Icon(Icons.search_rounded, size: 17, color: grey),
                            const SizedBox(width: 9),
                            Expanded(
                              child: label(name, max: 1, bold: i == selected),
                            ),
                            Icon(Icons.north_west, size: 14, color: grey),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      child: CompositedTransformTarget(
        link: anchor,
        child: ValueListenableBuilder(
          valueListenable: widget.input,
          builder: (c, value, _) => TextField(
            controller: widget.input,
            focusNode: widget.focus,
            style: const TextStyle(fontSize: 14),
            textInputAction: TextInputAction.search,
            onSubmitted: (s) => run(
              selected >= 0
                  ? options[selected]
                  : titleIndex.expanded(s.trim(), box.titles()),
            ),
            decoration: InputDecoration(
              hintText: b.maxWidth < 440 ? '片名、拼音或首字母' : '搜索影片、剧集、动漫，支持全拼和首字母',
              hintStyle: TextStyle(color: grey),
              prefixIcon: IconButton(
                tooltip: '搜索',
                onPressed: () =>
                    run(titleIndex.expanded(widget.input.text, box.titles())),
                icon: const Icon(Icons.search_rounded, size: 21),
              ),
              suffixIcon: value.text.isEmpty
                  ? (b.maxWidth < 400
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                label('Ctrl + K', color: grey, size: 12),
                              ],
                            ),
                          ))
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '清空搜索',
                          onPressed: widget.clear,
                          icon: const Icon(Icons.close, size: 16),
                        ),
                        TextButton(
                          onPressed: () => run(
                            titleIndex.expanded(
                              widget.input.text,
                              box.titles(),
                            ),
                          ),
                          child: const Text('搜索'),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _SearchRangeButton extends StatelessWidget {
  final String anchor;
  final SearchRange range;
  final void Function(SearchRange, String) choose;
  const _SearchRangeButton(this.anchor, this.range, this.choose);
  @override
  Widget build(BuildContext context) {
    final sites = searchSites(box.enabled, SearchRange.all, '');
    if (sites.isEmpty) return const SizedBox.shrink();
    final active = sites.where((s) => s['uid'] == anchor).firstOrNull;
    final selected = active ?? sites.first;
    final name = str(selected['name']);
    return PopupMenuButton<(SearchRange, String)>(
      tooltip: '搜索范围 · ${range.label} · $name',
      onSelected: (item) => choose(item.$1, item.$2),
      itemBuilder: (_) => [
        for (final item in SearchRange.values)
          PopupMenuItem(
            value: (item, str(selected['uid'])),
            child: Row(
              children: [
                Icon(item == range ? Icons.check : Icons.search, size: 17),
                gap,
                Expanded(
                  child: label(
                    item == SearchRange.all
                        ? '全部可搜索站点'
                        : '${item.label} · $name',
                    max: 1,
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          enabled: false,
          height: 32,
          child: Text('选择站点并仅搜索该站'),
        ),
        for (final s in sites)
          PopupMenuItem(
            value: (SearchRange.site, str(s['uid'])),
            child: label(s['name'], max: 1),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            label(range.label, bold: true, color: blue),
            Icon(Icons.expand_more, color: blue, size: 16),
          ],
        ),
      ),
    );
  }
}
