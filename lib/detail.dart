part of 'main.dart';

class Detail extends StatefulWidget {
  final J video;
  const Detail(this.video, {super.key});
  @override
  State<Detail> createState() => _Detail();
}

class _Detail extends State<Detail> {
  late J v = widget.video;
  bool busy = true, reverse = false, expanded = false, generating = false;
  String error = '', filter = '', summary = '', description = '';
  int line = 0, episode = 0, serial = 0, chunk = 0;
  static const chunkSize = 60;
  final filterField = TextEditingController();
  List<Line> ls = [];
  List<J> owners = [];
  bool expanding = false,
      selectedLine = false,
      needEpisode = false,
      inPlayer = false;
  RequestScope? requests;
  final choices = ValueNotifier<int>(0);
  List<J> get alternatives => maps(widget.video['alternates']);
  List<Episode> get eps => ls.isEmpty ? [] : ls[line].episodes;
  J? previous;
  @override
  void initState() {
    super.initState();
    load(v);
  }

  @override
  void dispose() {
    requests?.cancel();
    choices.dispose();
    filterField.dispose();
    super.dispose();
  }

  List<PlayTarget> _episodes = const [];
  (int, int, int, int)? _catalogueKey;
  List<PlayTarget> get catalogue {
    if (ls.isEmpty) return const [];
    final total = number(v['vod_total'], 0, max: 100000);
    final key = (serial, ls.length, line, total);
    if (_catalogueKey != key) {
      final plan = RoutePlan(
        ls,
        [for (final (i, l) in ls.indexed) routeKey(owners[i], l)],
        workKey(v),
        routeMemory,
        sources: [for (final owner in owners) str(owner['site']['uid'])],
      );
      _episodes = plan.catalogue(line, total: total > 0 ? total : null);
      _catalogueKey = key;
    }
    return _episodes;
  }

  void chooseLine(int index, {bool preserve = false}) {
    if (ls.isEmpty) return;
    final before = preserve ? eps[episode].name : str(previous?['episode']);
    line = index;
    final matched = exactEpisode(eps, before);
    needEpisode = matched == null && before.isNotEmpty;
    episode = matched ?? 0;
    if (preserve && needEpisode) toast('当前线路没有明确对应的「$before」，请重新选集');
    chunk = (reverse ? eps.length - 1 - episode : episode) ~/ chunkSize;
    filterField.clear();
    filter = '';
  }

  void restore() {
    previous = box.find('history', v);
    if (ls.isEmpty) return;
    final preferred =
        routeMemory.preferred(workKey(v)) ?? previous?['routeKey'];
    var best = ls.indexed.toList().indexWhere(
      (e) => routeKey(owners[e.$1], e.$2) == preferred,
    );
    if (best < 0) best = ls.indexWhere((l) => l.name == previous?['line']);
    if (previous != null &&
        (best < 0 ||
            exactEpisode(ls[best].episodes, str(previous?['episode'])) ==
                null)) {
      best = ls.indexWhere(
        (l) => exactEpisode(l.episodes, str(previous?['episode'])) != null,
      );
    }
    if (best < 0) {
      best = ls.indexWhere((l) => l.name.toLowerCase().contains('m3u8'));
    }
    if (best < 0) {
      best = ls.indexWhere(
        (l) => l.episodes.first.url.toLowerCase().contains('.m3u8'),
      );
    }
    chooseLine(best < 0 ? 0 : best);
    if (selectedLine) return;
    final chapters = catalogue;
    if (chapters.length >= 2) {
      if (previous == null) {
        line = chapters.first.line;
        episode = chapters.first.index;
      }
      final selected = chapters.indexOf((line: line, index: episode));
      chunk = selected < 0
          ? 0
          : (reverse ? chapters.length - 1 - selected : selected) ~/ chunkSize;
    } else if (previous == null) {
      episode =
          exactEpisode(eps, '1') ??
          exactEpisode(eps, '正片') ??
          eps.indexWhere((e) => e.name == '正片').clamp(0, eps.length - 1);
      chunk = (reverse ? eps.length - 1 - episode : episode) ~/ chunkSize;
    }
  }

  Future<void> load(J item, {bool force = false}) async {
    final id = ++serial;
    requests?.cancel();
    final operation = requests = RequestScope();
    setState(() {
      v = item;
      busy = true;
      error = summary = filter = '';
      line = episode = chunk = 0;
      filterField.clear();
      expanded = generating = false;
      ls = [];
      owners = [];
      selectedLine = needEpisode = false;
      expanding = false;
      previous = null;
      description = clean(v['vod_content']);
    });
    try {
      final loaded = await box.details(
        {
          ...item,
          if (widget.video['_subject'] is J)
            '_subject': widget.video['_subject'],
        },
        force: force,
        scope: operation,
      );
      if (!mounted || id != serial) return;
      v = loaded;
    } catch (e) {
      if (id == serial) error = friendly(e);
    }
    if (!mounted || id != serial) return;
    v = {...v, if (alternatives.length > 1) 'alternates': alternatives};
    ls = error.isNotEmpty ? [] : lines(v);
    owners = List.filled(ls.length, v, growable: true);
    description = clean(v['vod_content']);
    restore();
    final others = alternatives
        .where((e) => uid(e) != uid(v) && compatibleWork(e, v))
        .toList();
    expanding = others.isNotEmpty;
    setState(() => busy = false);
    if (!expanding) return;
    final currentRoutes = ls;
    await batch(others, (alt) async {
      if (!mounted || id != serial) return;
      try {
        final full = await box.details(
          {
            ...alt,
            if (widget.video['_subject'] is J)
              '_subject': widget.video['_subject'],
          },
          force: force,
          scope: operation,
        );
        if (!mounted || id != serial || !compatibleWork(full, v)) return;
        final added = lines(full);
        if (added.isEmpty) return;
        final wasEmpty = currentRoutes.isEmpty;
        for (final route in added) {
          owners.add(full);
          currentRoutes.add(route);
        }
        if (wasEmpty) error = '';
        if (!inPlayer &&
            (wasEmpty ||
                (!selectedLine && filter.isEmpty && chunk == 0 && !reverse))) {
          restore();
        }
        choices.value++;
        setState(() {});
      } catch (_) {
        // A failed alternate must never hide the selected site's episodes.
      }
    });
    if (mounted && id == serial) setState(() => expanding = false);
  }

  Future<void> ai() async {
    final id = serial;
    setState(() {
      summary = '正在生成…';
      generating = true;
    });
    try {
      final res = jsonDecode(
        await box.get(
          box.data['endpoint'],
          post: {
            'model': box.data['model'],
            'messages': [
              {
                'role': 'user',
                'content': '请根据以下资料给出简短中文无剧透看点，不要编造：${title(v)} $description',
              },
            ],
          },
          token: box.data['token'],
        ),
      );
      if (mounted && id == serial) {
        setState(() => summary = str(res['choices'][0]['message']['content']));
      }
    } catch (e) {
      if (mounted && id == serial) {
        setState(() => summary = '生成失败 · ${friendly(e)}');
      }
    } finally {
      if (mounted && id == serial) setState(() => generating = false);
    }
  }

  Future<void> play(int i, {int? source}) async {
    inPlayer = true;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Watch(
          video: v,
          lines: ls,
          origins: owners,
          updates: choices,
          line: source ?? line,
          index: i,
          pinned: selectedLine,
        ),
      ),
    );
    if (!mounted) return;
    inPlayer = false;
    needEpisode = false;
    final saved = box.find('history', v);
    setState(() {
      if (saved != null && saved != previous) {
        restore();
      } else if (source == null || source == line) {
        episode = i;
      }
    });
  }

  void favorite(bool remove) {
    try {
      final choices = maps(widget.video['alternates']);
      box.record('favorites', {
        ...v,
        if (choices.length > 1) 'alternates': choices,
      }, remove: remove);
      setState(() {});
      toast(remove ? '已取消收藏' : '已添加到收藏');
    } on FileSystemException catch (e) {
      toast(friendly(e));
    }
  }

  Widget info() {
    final fav = box.find('favorites', v) != null;
    final score = double.tryParse(str(v['vod_score'])) ?? 0;
    final compact = MediaQuery.sizeOf(context).height < 735;
    final resume = eps.isEmpty ? 0 : resumeSeconds(previous, eps[episode]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: compact ? 117 : 160,
          height: compact ? 175 : 240,
          child: poster(v),
        ),
        gap,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                title(v),
                style: TextStyle(
                  fontSize: 30,
                  fontFamily: displayFont,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 12),
              flow([
                if (score > 0 && score <= 10)
                  label(
                    '★ ${score.toStringAsFixed(1)}',
                    color: amber,
                    bold: true,
                    size: 17,
                  ),
                for (final k in [
                  'vod_year',
                  'vod_area',
                  'type_name',
                  'vod_remarks',
                ])
                  if (str(v[k]).isNotEmpty)
                    Container(
                      decoration: BoxDecoration(
                        color: pale,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: label(v[k], max: 1, color: blue, size: 12),
                    ),
              ]),
              gap,
              for (final e in {'导演': 'vod_director'}.entries)
                if (str(v[e.value]).isNotEmpty)
                  Tooltip(
                    message: str(v[e.value]),
                    child: label('${e.key}   ${str(v[e.value])}', max: 2),
                  ),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 8),
                if (expanded || description.length <= 110)
                  SelectableText(
                    description,
                    style: TextStyle(fontSize: 13, color: grey, height: 1.7),
                  )
                else
                  label(description, color: grey, max: 3),
                if (description.length > 110)
                  TextButton(
                    onPressed: () => setState(() => expanded = !expanded),
                    child: Text(expanded ? '收起简介' : '展开简介'),
                  ),
              ],
              gap,
              flow([
                btn(
                  needEpisode
                      ? '请重新选集'
                      : resume > 0
                      ? '继续 · ${eps[episode].name}  ${clockText(resume)}'
                      : '立即播放',
                  eps.isEmpty || busy || needEpisode
                      ? null
                      : () => play(episode),
                  primary: true,
                  icon: Icons.play_arrow_rounded,
                ),
                btn(
                  fav ? '已收藏' : '收藏',
                  () => favorite(fav),
                  icon: fav ? Icons.star : Icons.star_outline,
                ),
                if (str(box.data['endpoint']).isNotEmpty)
                  btn('AI 看点', generating || busy ? null : ai),
                if (ls.isNotEmpty)
                  label('${ls.length} 条线路  ·  ${eps.length} 集', color: grey),
              ]),
              if (summary.isNotEmpty) ...[gap, SelectableText(summary)],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final numbers = catalogue;
    final isSeries = numbers.length >= 2;
    final allEpisodes = !selectedLine && isSeries;
    final grid = allEpisodes
        ? numbers
        : [for (var i = 0; i < eps.length; i++) (line: line, index: i)];
    String name(PlayTarget t) => ls[t.line].episodes[t.index].name;
    final matches = grid
        .where(
          (t) =>
              filter.isEmpty ||
              name(t).toLowerCase().contains(filter.toLowerCase()),
        )
        .toList();
    String routeName(int i) => [
      if (alternatives.length > 1) str(owners[i]['site']['name']),
      ls[i].name,
    ].join(' · ');
    final compact = MediaQuery.sizeOf(context).height < 735;
    final shown = (reverse ? matches.reversed : matches)
        .skip(chunk * chunkSize)
        .take(chunkSize);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    btn(
                      '返回',
                      () => Navigator.pop(context),
                      icon: Icons.arrow_back,
                    ),
                    gap,
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            label(
                              alternatives.length > 1
                                  ? '切换站点'
                                  : v['site']['name'],
                              color: grey,
                            ),
                            if (alternatives.length > 1)
                              for (final alt in alternatives) ...[
                                const SizedBox(width: 8),
                                tab(
                                  str(alt['site']['name']),
                                  uid(alt) == uid(v),
                                  () => load(alt),
                                ),
                              ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: edge),
              Expanded(
                child: page([
                  ClipRRect(
                    borderRadius: BorderRadius.circular(17),
                    child: Stack(
                      children: [
                        Positioned.fill(child: _Atmosphere(v, detail: true)),
                        Padding(
                          padding: const EdgeInsets.all(18),
                          child: info(),
                        ),
                      ],
                    ),
                  ),
                  if (!compact && str(v['vod_actor']).isNotEmpty)
                    _castRow(
                      str(v['vod_actor']),
                      (name) => Navigator.pop(context, name),
                    ),
                  gap,
                  if (expanding) const LinearProgressIndicator(minHeight: 2),
                  if (busy)
                    const LinearProgressIndicator(minHeight: 2)
                  else ...[
                    if (error.isNotEmpty)
                      empty(error, () => load(v, force: true)),
                    if (ls.isEmpty && error.isEmpty && !expanding)
                      empty('暂无可播放剧集，请尝试切换站点', () => load(v, force: true))
                    else if (ls.isNotEmpty) ...[
                      Row(
                        children: [
                          Expanded(
                            child: label(
                              numbers.isEmpty
                                  ? '选集'
                                  : '选集  ·  可用 ${numbers.length} 集',
                              bold: true,
                              size: 17,
                              max: 1,
                            ),
                          ),
                          if (ls.length > 1)
                            PopupMenuButton<int>(
                              tooltip: '选择播放线路',
                              initialValue: selectedLine ? line : -1,
                              onSelected: (i) => setState(() {
                                selectedLine = i >= 0;
                                if (i < 0) {
                                  restore();
                                } else {
                                  chooseLine(i, preserve: true);
                                }
                              }),
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: -1,
                                  child: Text('自动选线'),
                                ),
                                for (final (i, l) in ls.indexed)
                                  PopupMenuItem(
                                    value: i,
                                    child: label(
                                      '${routeName(i)}  ·  ${l.episodes.length} 集',
                                      max: 2,
                                    ),
                                  ),
                              ],
                              child: Container(
                                constraints: BoxConstraints(
                                  maxWidth:
                                      MediaQuery.sizeOf(context).width < 920
                                      ? 155
                                      : 285,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: pale,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      selectedLine
                                          ? Icons.lock_outline
                                          : Icons.alt_route_rounded,
                                      color: blue,
                                      size: 16,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: label(
                                        selectedLine
                                            ? routeName(line)
                                            : '自动选线 · ${ls.length} 条',
                                        color: blue,
                                        max: 1,
                                        bold: true,
                                      ),
                                    ),
                                    Icon(
                                      Icons.expand_more,
                                      size: 16,
                                      color: blue,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          gap,
                          SizedBox(
                            width: 157,
                            child: TextField(
                              controller: filterField,
                              decoration: InputDecoration(
                                hintText: '筛选剧集',
                                prefixIcon: const Icon(Icons.search, size: 19),
                                suffixIcon: filter.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: '清空',
                                        onPressed: () => setState(() {
                                          filterField.clear();
                                          filter = '';
                                          chunk = 0;
                                        }),
                                        icon: const Icon(Icons.close, size: 15),
                                      ),
                              ),
                              onChanged: (s) => setState(() {
                                filter = s.trim();
                                chunk = 0;
                              }),
                            ),
                          ),
                          gap,
                          btn(
                            reverse ? '正序' : '倒序',
                            () => setState(() {
                              reverse = !reverse;
                              chunk = 0;
                            }),
                            icon: Icons.sort,
                          ),
                        ],
                      ),
                      gap,
                      if (matches.length > chunkSize) ...[
                        flow([
                          for (int k = 0; k * chunkSize < matches.length; k++)
                            tab(
                              '${k * chunkSize + 1} – ${((k + 1) * chunkSize).clamp(1, matches.length)}',
                              k == chunk,
                              () => setState(() => chunk = k),
                            ),
                        ]),
                        gap,
                      ],
                      if (matches.isEmpty)
                        empty('没有匹配的剧集')
                      else
                        flow([
                          for (final i in shown)
                            Tooltip(
                              message: '${name(i)} · ${routeName(i.line)}',
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 94,
                                  maxWidth: 260,
                                ),
                                child: btn(
                                  name(i),
                                  () => play(i.index, source: i.line),
                                  primary:
                                      !needEpisode &&
                                      i.index == episode &&
                                      i.line == line &&
                                      previous != null,
                                ),
                              ),
                            ),
                        ]),
                    ],
                  ],
                  if (compact && str(v['vod_actor']).isNotEmpty)
                    _castRow(
                      str(v['vod_actor']),
                      (name) => Navigator.pop(context, name),
                    ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
