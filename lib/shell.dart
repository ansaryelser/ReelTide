part of 'main.dart';

class Shell extends StatefulWidget {
  const Shell({super.key, this.version = ''});
  final String version;
  @override
  State<Shell> createState() => _Shell();
}

class _Shell extends State<Shell> {
  final search = TextEditingController();
  final shellFocus = FocusNode(debugLabel: '导航');
  final searchFocus = FocusNode(debugLabel: '全局搜索');
  final recentTerms = <String>[];
  final visited = <int>{0};
  final versions = List.filled(7, 0);
  int index = 0;
  bool slim = box.data['slim'] == true, busy = false, history = false;
  String query = '', siteId = '', type = '', anchor = '';
  SearchRange range = SearchRange.all;
  bool reloadSearch = false;
  RequestScope? syncScope;

  void checkSearchScope() {
    if (anchor.isEmpty ||
        box.enabled.any((s) => s['uid'] == anchor && !off(s['searchable']))) {
      return;
    }
    if (range != SearchRange.all) {
      // Restoring an unavailable private scope must never resend the user's
      // previous term to every enabled provider.
      query = '';
      reloadSearch = false;
      versions[2]++;
    }
    anchor = '';
    range = SearchRange.all;
  }

  static const names = ['首页', '分类浏览', '聚合搜索', '电视直播', '收藏与历史', '影视源', '设置'];
  static const icons = [
    Icons.home_outlined,
    Icons.grid_view_rounded,
    Icons.search,
    Icons.live_tv_outlined,
    Icons.star_border_rounded,
    Icons.layers_outlined,
    Icons.tune_rounded,
  ];

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(onShortcut);
    const MethodChannel('reeltide/window').setMethodCallHandler((call) async {
      if (call.method == 'focusSearch' &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        focusSearch();
      }
    });
    if (box.recoveryNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) toast(box.recoveryNotice!);
      });
    }
  }

  void go(int n, {String? site, String t = '', bool? recent}) {
    shellFocus.requestFocus();
    setState(() {
      index = n;
      visited.add(n);
      if (site != null) {
        siteId = site;
        if (range == SearchRange.all) anchor = site;
        type = t;
        versions[1]++;
      }
      if (recent != null) {
        history = recent;
        versions[4]++;
      }
    });
    if (n == 2 && query.isEmpty) focusSearch();
  }

  KeyEventResult onShortcut(KeyEvent event) {
    if (!mounted ||
        event is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed &&
        (event.logicalKey == LogicalKeyboardKey.keyK ||
            event.logicalKey == LogicalKeyboardKey.keyF ||
            event.physicalKey == PhysicalKeyboardKey.keyK ||
            event.physicalKey == PhysicalKeyboardKey.keyF)) {
      focusSearch();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f5) {
      refresh();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void selectAnchor(String id) => setState(() => anchor = id);
  void focusSearch() {
    searchFocus.requestFocus();
    search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: search.text.length,
    );
  }

  void submit(String s) {
    final term = s.trim();
    if (term.isEmpty) {
      focusSearch();
      return;
    }
    reloadSearch = term == query;
    search.text = term;
    recentTerms.remove(term);
    recentTerms.insert(0, term);
    if (recentTerms.length > 10) recentTerms.removeLast();
    query = term;
    versions[2]++;
    go(2);
  }

  void updateLibrary() {
    if (mounted) setState(() {});
  }

  void updateCounts() {
    box.invalidate();
    if (mounted) {
      setState(() {
        visited.removeWhere((n) => n != index && n != 6);
        if (index < 5) versions[index]++;
        siteId = type = '';
        checkSearchScope();
      });
    }
  }

  void refresh() {
    if (index == 6 || busy) return;
    box.invalidate();
    setState(() => versions[index]++);
  }

  Future<void> sync() async {
    if (box.active.isEmpty) {
      go(6);
      toast('请先启用或添加配置源');
      return;
    }
    final scope = syncScope = RequestScope();
    setState(() => busy = true);
    final List<String> failures;
    try {
      failures = await box.syncAll(scope);
    } on RequestCancelled {
      if (mounted) toast('已取消同步，保留原配置');
      return;
    } catch (e) {
      if (mounted) toast('同步失败，保留原配置 · ${friendly(e)}');
      return;
    } finally {
      syncScope = null;
      scope.cancel();
      if (mounted) setState(() => busy = false);
    }
    if (!mounted) return;
    setState(() {
      visited.removeWhere((n) => n != index && n != 6);
      if (index != 6) versions[index]++;
      checkSearchScope();
    });
    toast(
      failures.isEmpty
          ? '配置同步完成'
          : '${failures.length} 个配置源同步失败，保留原数据\n${failures.first}',
    );
  }

  @override
  void dispose() {
    const MethodChannel('reeltide/window').setMethodCallHandler(null);
    FocusManager.instance.removeEarlyKeyEventHandler(onShortcut);
    syncScope?.cancel();
    shellFocus.dispose();
    search.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  Widget content(int i) => switch (i) {
    0 => home(),
    1 => Catalog(siteId: siteId, type: type),
    2 =>
      query.isEmpty
          ? searchStart()
          : Catalog(
              query: query,
              range: range,
              anchor: anchor,
              reload: reloadSearch,
            ),
    3 => const Live(),
    4 => Library(history),
    5 => Sites(updateCounts),
    _ => Settings(updateCounts),
  };
  Widget searchStart() => page([
    heading('聚合搜索', '输入片名后按回车，可切换本站、同组或全部站点。'),
    if (recentTerms.isNotEmpty) ...[
      label('本次搜索', size: 16, bold: true),
      gap,
      flow([
        for (final q in recentTerms) tab(q, false, () => submit(q)),
        TextButton(
          onPressed: () => setState(recentTerms.clear),
          child: const Text('清空'),
        ),
      ]),
    ] else
      Center(
        child: Padding(
          padding: const EdgeInsets.only(top: 56),
          child: Column(
            children: [
              Icon(Icons.manage_search_outlined, size: 54, color: blue),
              gap,
              label('按 Ctrl + K 快速定位搜索框', color: grey),
              gap,
              btn('输入片名', focusSearch, primary: true),
            ],
          ),
        ),
      ),
  ]);
  Widget navigation(bool narrow, bool auto) {
    final counts = {5: box.sites.length, 6: box.sources.length};
    return SizedBox(
      width: narrow ? 66 : 188,
      child: ColoredBox(
        color: surface,
        child: Column(
          children: [
            SizedBox(
              height: 68,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: narrow ? 0 : 17),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const CustomPaint(
                      size: Size.square(35),
                      painter: TideMark(),
                    ),
                    if (!narrow) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: label('映潮 ReelTide', bold: true, size: 17),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                children: [
                  for (int i = 0; i < names.length; i++) ...[
                    if (i == 5)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 14,
                        ),
                        child: Divider(height: 1, color: edge),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Tooltip(
                        message: narrow ? names[i] : '',
                        child: Material(
                          borderRadius: BorderRadius.circular(10),
                          color: index == i ? pale : Colors.transparent,
                          child: InkWell(
                            onTap: () => go(i),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              height: 44,
                              padding: EdgeInsets.symmetric(
                                horizontal: narrow ? 0 : 13,
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    icons[i],
                                    size: 21,
                                    color: index == i ? blue : grey,
                                  ),
                                  if (!narrow) ...[
                                    const SizedBox(width: 13),
                                    Expanded(
                                      child: label(
                                        names[i],
                                        size: 14,
                                        max: 1,
                                        bold: index == i,
                                        color: index == i ? blue : ink,
                                      ),
                                    ),
                                    if (counts.containsKey(i))
                                      label(counts[i], color: grey, size: 12),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!auto)
              IconButton(
                tooltip: narrow ? '展开侧栏' : '收起侧栏',
                onPressed: () {
                  setState(() => slim = !slim);
                  box.data['slim'] = slim;
                  saveChanges();
                },
                icon: Icon(
                  narrow
                      ? Icons.keyboard_double_arrow_right
                      : Icons.keyboard_double_arrow_left,
                  size: 19,
                  color: grey,
                ),
              ),
            gap,
          ],
        ),
      ),
    );
  }

  Widget topBar(bool narrow) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
    child: Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: _QueryField(
                input: search,
                focus: searchFocus,
                recent: recentTerms,
                submit: submit,
                clear: () {
                  search.clear();
                  if (index == 2) setState(() => query = '');
                  focusSearch();
                },
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _SearchRangeButton(anchor, range, (value, uid) {
          setState(() {
            anchor = uid;
            range = value;
          });
          if (index == 2 && query.isNotEmpty) {
            submit(query);
          } else {
            focusSearch();
          }
        }),
        const SizedBox(width: 8),
        Tooltip(
          message: busy ? '取消批量同步' : '同步所有启用的配置源',
          child: TextButton.icon(
            onPressed: busy ? syncScope?.cancel : sync,
            icon: busy
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync, size: 18),
            label: Text(busy ? '停止同步' : '同步配置'),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: '外观',
          icon: Icon(
            night ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            size: 20,
          ),
          initialValue: str(box.data['appearance'] ?? 'light'),
          onSelected: (v) =>
              context.findAncestorStateOfType<_App>()?.appearance(v),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'light', child: Text('浅色')),
            PopupMenuItem(value: 'dark', child: Text('深色')),
            PopupMenuItem(value: 'system', child: Text('跟随系统')),
          ],
        ),
        if (!narrow && widget.version.isNotEmpty) ...[
          gap,
          label('v${widget.version}', color: grey, size: 12),
        ],
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final auto = MediaQuery.sizeOf(context).width < 940;
    final narrow = auto || slim;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          shellFocus.requestFocus();
        },
      },
      child: Focus(
        focusNode: shellFocus,
        autofocus: true,
        child: Scaffold(
          body: Row(
            children: [
              navigation(narrow, auto),
              VerticalDivider(width: 1, color: edge),
              Expanded(
                child: Column(
                  children: [
                    topBar(narrow),
                    Divider(height: 1, color: edge),
                    Expanded(
                      child: IndexedStack(
                        index: index,
                        sizing: StackFit.expand,
                        children: [
                          for (int i = 0; i < names.length; i++)
                            if (visited.contains(i))
                              TickerMode(
                                key: ValueKey('$i-${versions[i]}'),
                                enabled: index == i,
                                child: ExcludeFocus(
                                  excluding: index != i,
                                  child: PrimaryScrollController.none(
                                    child: content(i),
                                  ),
                                ),
                              )
                            else
                              const SizedBox.shrink(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget home() {
    final hist = maps(box.data['history']);
    final rows = box.sections;
    final sources = box.active.length;
    final total = box.enabled.length;
    return page([
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label('发现', size: 25, bold: true),
                if (rows.isNotEmpty)
                  label(
                    '$sources 个订阅   ·   $total 个影视源   ·   ${rows.length} 个栏目',
                    size: 12,
                    color: grey,
                    max: 1,
                  ),
              ],
            ),
          ),
          btn('片库与榜单', () async {
            final term = await Navigator.push<String>(
              context,
              MaterialPageRoute(
                builder: (_) => _RankingPage(range: range, anchor: anchor),
              ),
            );
            if (!mounted) return;
            updateLibrary();
            if (term != null && term.isNotEmpty) submit(term);
          }, icon: Icons.leaderboard_outlined),
          if (hist.isNotEmpty)
            TextButton.icon(
              onPressed: () => go(4, recent: true),
              icon: const Icon(Icons.history, size: 17),
              label: const Text('观看历史'),
            ),
          Tooltip(
            message: '刷新内容  F5',
            child: IconButton(
              onPressed: refresh,
              icon: const Icon(Icons.refresh_rounded, size: 21),
            ),
          ),
          IconButton(
            tooltip: '管理配置源',
            onPressed: () => go(6),
            icon: const Icon(Icons.tune, size: 20),
          ),
        ],
      ),
      gap,
      if (rows.isNotEmpty && box.data['spotlight'] != false)
        _Spotlight(rows, visible: index == 0),
      if (hist.isNotEmpty) ...[
        Row(
          children: [
            Expanded(child: label('继续观看', bold: true, size: 17)),
            TextButton(
              onPressed: () => go(4, recent: true),
              child: const Text('全部记录 →'),
            ),
          ],
        ),
        SizedBox(
          height: 99,
          child: ListView.separated(
            primary: false,
            scrollDirection: Axis.horizontal,
            itemCount: hist.length,
            itemBuilder: (c, i) {
              final v = hist[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(13),
                  onTap: () => detail(c, v),
                  child: SizedBox(
                    width: 240,
                    child: panel(
                      Row(
                        children: [
                          SizedBox(width: 50, height: 72, child: poster(v)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                label(title(v), bold: true, size: 14, max: 1),
                                const SizedBox(height: 4),
                                label(
                                  progressText(v),
                                  color: grey,
                                  max: 1,
                                  size: 12,
                                ),
                                const SizedBox(height: 9),
                                LinearProgressIndicator(
                                  value: (v['ratio'] as num?)?.toDouble() ?? 0,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      pad: 8,
                    ),
                  ),
                ),
              );
            },
            separatorBuilder: (_, _) => gap,
          ),
        ),
        gap,
      ],
      if (rows.isEmpty)
        panel(
          Column(
            children: [
              gap,
              Icon(Icons.video_library_outlined, size: 38, color: blue),
              gap,
              label('暂无可展示的首页栏目', size: 18, bold: true),
              gap,
              label('添加订阅或启用影视源后，首页会显示最新内容。', color: grey),
              gap,
              flow([
                btn('管理配置源', () => go(6), primary: true),
                btn('查看影视源', () => go(5)),
              ]),
              gap,
            ],
          ),
          color: surface,
        ),
      for (final (i, r) in rows.indexed)
        Shelf(
          r,
          () => go(1, site: r['site']['uid'], t: str(r['typeId'])),
          key: ValueKey('$i-${r["site"]["uid"]}-${r["typeId"]}'),
        ),
    ]);
  }
}

class Shelf extends StatefulWidget {
  final J row;
  final VoidCallback more;
  const Shelf(this.row, this.more, {super.key});
  @override
  State<Shelf> createState() => _Shelf();
}

class _Shelf extends State<Shelf> {
  final scroll = ScrollController();
  Future<J> load({bool force = false}) =>
      box.fetch(widget.row['site'], t: str(widget.row['typeId']), force: force);
  late Future<J> request = load();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void step(int direction) {
    if (!scroll.hasClients) return;
    final p = scroll.position;
    final target = (p.pixels + direction * (p.viewportDimension + 16)).clamp(
      0.0,
      p.maxScrollExtent,
    );
    scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final cols = ((c.maxWidth + 16) / 168).round().clamp(2, 16);
      final width = (c.maxWidth - (cols - 1) * 16) / cols;
      final height =
          width * 1.46 + 19 + MediaQuery.textScalerOf(context).scale(26) * 1.5;
      return FutureBuilder(
        future: request,
        builder: (c, s) {
          final data = maps(s.data?['list']);
          final loading = s.connectionState != ConnectionState.done;
          return Column(
            children: [
              Row(
                children: [
                  Container(
                    height: 17,
                    width: 4,
                    decoration: BoxDecoration(
                      color: blue,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: label(
                            widget.row['title'],
                            bold: true,
                            size: 17,
                            max: 1,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: label(
                            widget.row['site']['name'],
                            size: 12,
                            color: grey,
                            max: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (data.length > cols)
                    ListenableBuilder(
                      listenable: scroll,
                      builder: (c, _) => Row(
                        children: [
                          for (final d in [-1, 1])
                            IconButton(
                              tooltip: d < 0 ? '上一组' : '下一组',
                              onPressed:
                                  (scroll.hasClients &&
                                          scroll.position.hasContentDimensions
                                      ? (d < 0
                                                ? scroll.position.extentBefore
                                                : scroll.position.extentAfter) <
                                            1
                                      : d < 0)
                                  ? null
                                  : () => step(d),
                              icon: Icon(
                                d < 0
                                    ? Icons.chevron_left
                                    : Icons.chevron_right,
                                size: 20,
                              ),
                            ),
                        ],
                      ),
                    ),
                  TextButton(
                    onPressed: widget.more,
                    child: const Text('分类浏览 →'),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              if (loading)
                SizedBox(
                  height: height,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < cols; i++) ...[
                        if (i > 0) gap,
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: subtle,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                height: 12,
                                width: width * 0.65,
                                color: subtle,
                              ),
                              const SizedBox(height: 28),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                )
              else if (data.isEmpty)
                empty(
                  s.hasError ? friendly(s.error!) : '暂无更新',
                  () => setState(() => request = load(force: true)),
                )
              else
                SizedBox(
                  height: height,
                  child: ListView.separated(
                    controller: scroll,
                    scrollDirection: Axis.horizontal,
                    itemCount: data.length,
                    itemBuilder: (c, i) => SizedBox(
                      width: width,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: card(c, data[i]),
                      ),
                    ),
                    separatorBuilder: (_, _) => gap,
                  ),
                ),
              gap,
            ],
          );
        },
      );
    },
  );
}
