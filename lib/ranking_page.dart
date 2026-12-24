part of 'main.dart';

class _RankingPage extends StatefulWidget {
  final SearchRange range;
  final String anchor;
  const _RankingPage({required this.range, required this.anchor});
  @override
  State<_RankingPage> createState() => _RankingState();
}

class _RankingState extends State<_RankingPage> {
  final scroll = ScrollController();
  final field = TextEditingController();
  final local = <J>[];
  Boards boards = {};
  bool external = false, loading = false;
  RequestScope? operation;
  String board = '', category = '', filter = '', issue = '';
  Ranking ranking = Ranking.picks;
  Timer? debounce;
  int count = 0, done = 0;
  List<J> get entries => external ? boards[board] ?? [] : local;
  bool get hasSource => str(box.data['boardSource']).isNotEmpty;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    debounce?.cancel();
    operation?.cancel();
    scroll.dispose();
    field.dispose();
    super.dispose();
  }

  void change(VoidCallback update) {
    setState(update);
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Future<void> preferences() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => const _BoardDialog(),
    );
    if (!mounted || changed != true) return;
    boards = {};
    external = hasSource;
    ranking = Ranking.picks;
    await load(force: true);
  }

  Future<void> load({bool force = false}) async {
    operation?.cancel();
    final scope = operation = RequestScope();
    change(() {
      category = issue = '';
      done = count = 0;
      loading = true;
    });
    try {
      if (external) {
        if (boards.isEmpty || force) {
          final data = await box.boards(
            str(box.data['boardSource']),
            str(box.data['boardAuthorization']),
            scope,
          );
          scope.check();
          boards = data;
        }
        if (!boards.containsKey(board)) board = boards.keys.first;
      } else if (local.isEmpty || force) {
        final rows = box.sections.take(16).toList();
        final known = rows.map((r) => r['site']['uid']).toSet();
        for (final s in box.cms) {
          if (rows.length >= 16) break;
          if (known.add(s['uid']) &&
              classify(s) != SiteKind.alist &&
              classify(s) != SiteKind.paired) {
            rows.add({'site': s});
          }
        }
        final feeds = List.generate(rows.length, (_) => <J>[]);
        int failed = 0;
        count = rows.length;
        await batch(rows.indexed, (pair) async {
          if (scope.cancelled) return;
          final (index, row) = pair;
          try {
            final feed = await box.fetch(
              row['site'],
              t: str(row['typeId']),
              scope: scope,
              force: force,
            );
            feeds[index] = maps(feed['list']);
          } catch (_) {
            failed++;
          }
          if (mounted && !scope.cancelled) setState(() => done++);
        });
        scope.check();
        local
          ..clear()
          ..addAll(combineShelves(feeds));
        if (failed > 0) issue = '$failed 个栏目暂时不可用';
      }
    } on RequestCancelled {
      return;
    } catch (e) {
      issue = e is HttpException
          ? '榜单读取失败，请检查权限或地址'
          : e is FileSystemException
          ? '榜单文件无法读取，请重新选择'
          : '无法读取榜单，请检查连接或 JSON 格式';
    } finally {
      if (mounted && operation == scope) setState(() => loading = false);
    }
  }

  Future<void> open(J entry) async {
    final source = external
        ? await showDialog<J>(
            context: context,
            builder: (_) => _SubjectDialog(entry, widget.range, widget.anchor),
          )
        : entry;
    if (!mounted || source == null) return;
    final term = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => Detail(source)),
    );
    if (mounted && term != null && term.isNotEmpty) {
      Navigator.pop(context, term);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = entries
        .map((e) => categoryName(str(e['type_name'])))
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    final list = rankWorks(entries, ranking, channel: category, query: filter);
    final summary = switch (ranking) {
      Ranking.picks =>
        external ? '按榜单原顺序排列，选择作品后查找播放源' : '交错展示前 16 个可用栏目，自动合并同一作品',
      Ranking.score => '按来源提供的有效评分排序，满分 10 分',
      Ranking.recent => '按更新时间排序，缺少时间时参考上映日期或年份',
    };
    return Scaffold(
      appBar: AppBar(
        backgroundColor: backdrop,
        title: label('片库与榜单', size: 19, bold: true),
        actions: [
          btn('配置榜单', preferences, icon: Icons.tune_rounded),
          IconButton(
            tooltip: '刷新榜单',
            onPressed: loading ? null : () => load(force: true),
            icon: const Icon(Icons.refresh),
          ),
          gap,
        ],
      ),
      body: page([
        Row(
          children: [
            tab('站点片库', !external, () {
              if (external) {
                external = false;
                load();
              }
            }),
            const SizedBox(width: 8),
            tab('我的榜单', external, () {
              if (!hasSource) {
                preferences();
                return;
              }
              if (!external) {
                external = true;
                load();
              }
            }),
            const Spacer(),
            SizedBox(
              width: 222,
              child: TextField(
                controller: field,
                decoration: InputDecoration(
                  hintText: '片名、拼音或演员',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: field.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空筛选',
                          onPressed: () {
                            debounce?.cancel();
                            field.clear();
                            change(() => filter = '');
                          },
                          icon: const Icon(Icons.close, size: 16),
                        ),
                ),
                onChanged: (s) {
                  debounce?.cancel();
                  debounce = Timer(const Duration(milliseconds: 180), () {
                    if (mounted) change(() => filter = s.trim());
                  });
                },
              ),
            ),
          ],
        ),
        gap,
        if (external && boards.length > 1) ...[
          flow([
            for (final name in boards.keys)
              tab(
                name,
                board == name,
                () => change(() {
                  board = name;
                  category = '';
                }),
              ),
          ]),
          gap,
        ],
        flow([
          for (final e in Ranking.values)
            tab(e.name, ranking == e, () => change(() => ranking = e)),
          if (categories.isNotEmpty)
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<String>(
                key: ValueKey((board, category, external)),
                isExpanded: true,
                isDense: true,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                ),
                initialValue: categories.contains(category) ? category : '',
                items: [
                  const DropdownMenuItem(value: '', child: Text('全部频道')),
                  for (final c in categories)
                    DropdownMenuItem(value: c, child: label(c, max: 1)),
                ],
                onChanged: (c) => change(() => category = c ?? ''),
              ),
            ),
        ]),
        const SizedBox(height: 12),
        label(
          loading
              ? '正在读取${count == 0 ? "作品资料" : " $done / $count 个栏目"}…'
              : '${list.length} 部  ·  $summary',
          size: 12,
          color: grey,
        ),
        gap,
        if (loading)
          LinearProgressIndicator(
            value: count == 0 ? null : done / count,
            minHeight: 2,
          ),
        if (issue.isNotEmpty && !loading) empty(issue, () => load(force: true)),
        if (!loading && list.isEmpty && issue.isEmpty)
          empty(entries.isEmpty ? '暂无作品，请添加站点或配置个人榜单' : '当前筛选没有作品，试试其他频道或排序'),
        if (!loading && list.isNotEmpty)
          _VideoGrid(
            list,
            open: open,
            ranked: external || ranking != Ranking.picks,
          ),
      ], controller: scroll),
    );
  }
}

class _BoardDialog extends StatefulWidget {
  const _BoardDialog();
  @override
  State<_BoardDialog> createState() => _BoardSettings();
}

class _BoardSettings extends State<_BoardDialog> {
  final source = TextEditingController(text: str(box.data['boardSource']));
  final token = TextEditingController(
    text: str(box.data['boardAuthorization']),
  );
  String issue = '';
  @override
  void initState() {
    super.initState();
    source.addListener(() {
      if (source.text.trim() != str(box.data['boardSource']) &&
          token.text.isNotEmpty) {
        token.clear();
      }
    });
  }

  @override
  void dispose() {
    source.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> choose() async {
    try {
      final file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (mounted && file?.files.single.path != null) {
        source.text = file!.files.single.path!;
      }
    } catch (_) {
      if (mounted) setState(() => issue = '选择文件失败');
    }
  }

  void save() {
    final path = source.text.trim(), auth = token.text.trim();
    if (path.isNotEmpty &&
        (web(path)
            ? Uri.parse(path).userInfo.isNotEmpty
            : !File(path).isAbsolute)) {
      setState(() => issue = '请输入不含账号的 HTTP(S) 地址或选择本地文件');
      return;
    }
    if (auth.isNotEmpty &&
        (!web(path) ||
            Uri.parse(path).scheme != 'https' ||
            auth.codeUnits.any((c) => c < 32 || c > 126))) {
      setState(() => issue = '携带授权信息时需要 HTTPS 地址和有效的请求头');
      return;
    }
    final before = box.data;
    box.data = {...before, 'boardSource': path, 'boardAuthorization': auth};
    if (!saveChanges()) {
      box.data = before;
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('配置作品榜单'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label(
              '使用有权访问的 JSON 片单，支持 subjects、items、list 或 channels。应用只读取作品资料，留空可停用。',
              color: grey,
            ),
            gap,
            TextField(
              controller: source,
              decoration: InputDecoration(
                labelText: '榜单地址或 JSON 文件',
                suffixIcon: IconButton(
                  tooltip: '选择榜单文件',
                  onPressed: choose,
                  icon: const Icon(Icons.folder_open),
                ),
              ),
            ),
            gap,
            TextField(
              controller: token,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Authorization（可选）',
                hintText: 'Bearer …',
              ),
            ),
            gap,
            label(
              '仅在打开个人榜单时访问。授权值明文保存在本机，不会发送给封面或播放站点。修改地址会清除旧授权。',
              size: 12,
              color: grey,
            ),
            if (issue.isNotEmpty) label(issue, color: Colors.deepOrange),
          ],
        ),
      ),
    ),
    actions: [
      btn('取消', () => Navigator.pop(context)),
      btn('保存榜单', save, primary: true),
    ],
  );
}
