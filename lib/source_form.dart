part of 'main.dart';

String shortEndpoint(J site) {
  final raw = siteBase(site);
  final uri = Uri.tryParse(raw);
  if (uri == null || !web(raw)) return classify(site).label;
  return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
}

class _SourceForm extends StatefulWidget {
  final J? initial;
  const _SourceForm(this.initial);
  @override
  State<_SourceForm> createState() => _SourceFormState();
}

class _SourceFormState extends State<_SourceForm> {
  late final J initial = widget.initial ?? {};
  late String kind = str(initial['adapter'] ?? 'alist');
  late String version = str(initial['version'] ?? 'auto');
  late bool home = initial['home'] == true,
      searchable = !off(initial['searchable']);
  late final fields = {
    for (final k in [
      'name',
      'api',
      'group',
      'root',
      'token',
      'password',
      'advanced',
    ])
      k: TextEditingController(
        text: k == 'advanced'
            ? initial[k] == null
                  ? ''
                  : const JsonEncoder.withIndent('  ').convert(initial[k])
            : str(initial[k]),
      ),
  };
  String error = '';
  late String origin = hostOf(str(initial['api']));
  String hostOf(String url) => web(url) ? Uri.parse(url).origin : '';
  void updateOrigin(String raw) {
    final next = hostOf(raw.trim());
    if (origin == next) return;
    origin = next;
    if (fields['token']!.text.isNotEmpty ||
        fields['password']!.text.isNotEmpty) {
      fields['token']!.clear();
      fields['password']!.clear();
      setState(() => error = '服务地址已更换，请重新填写令牌和目录密码');
    }
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  static const types = {
    'alist': '个人媒体库 · AList',
    'cms': '采集站 · XML / JSON',
    't4': '远程服务 · T4',
    'catopen': '远程服务 · CatOpen',
    'appysv2': 'AppYs 接口',
    'rule': '声明式网页规则',
  };
  Widget entry(
    String key,
    String label, {
    String? hint,
    bool password = false,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: fields[key],
      onChanged: key == 'api' ? updateOrigin : null,
      autocorrect: !password,
      enableSuggestions: !password,
      obscureText: password,
      maxLines: lines,
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );
  Future<void> pickRule() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['js', 'json', 'txt'],
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final file = File(path);
      if (await file.length() > 2000000) {
        throw const FormatException('规则超过 2 MB');
      }
      final data = ruleData(await file.readAsString());
      if (!mounted) return;
      fields['advanced']!.text = const JsonEncoder.withIndent(
        '  ',
      ).convert(data);
      if (fields['api']!.text.isEmpty) {
        fields['api']!.text = str(data['host'] ?? data['主页url']);
      }
      if (fields['name']!.text.isEmpty) {
        fields['name']!.text = str(data['title']);
      }
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
  }

  Future<void> save() async {
    final values = fields.map((k, c) => MapEntry(k, c.text.trim()));
    try {
      final address = values['api']!;
      if (!web(address) || Uri.parse(address).userInfo.isNotEmpty) {
        throw const FormatException('请填写不含用户名和密码的 HTTP(S) 站点地址');
      }
      final extra = values['advanced']!.isEmpty
          ? <String, dynamic>{}
          : kind == 'rule'
          ? ruleData(values['advanced']!)
          : decodeObject(values['advanced']!);
      if (kind == 'rule' && extra.isEmpty) {
        throw const FormatException('请粘贴规则或填写带 ext 的规则地址');
      }
      final previous = hostOf(str(initial['api']));
      if (previous.isNotEmpty &&
          previous != hostOf(address) &&
          initial['advanced'] != null &&
          extra.isNotEmpty) {
        final accept = await confirm(
          context,
          '服务地址已更换。附加配置可能含有原站点的请求头和凭据，确认已检查并可用于 ${hostOf(address)}？',
        );
        if (!mounted || !accept) return;
      }
      final config = kind == 'rule' && !extra.containsKey('ext')
          ? {'ext': extra}
          : extra;
      final site = <String, dynamic>{
        ...config,
        'key':
            initial['key'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
        'name': values['name']!.isEmpty
            ? Uri.parse(address).host
            : values['name'],
        'group': values['group'],
        'api': address,
        'adapter': kind,
        'home': home,
        'searchable': searchable ? 1 : 0,
        if (kind == 'alist') ...{
          'version': version,
          'root': values['root'],
          'token': values['token'],
          'password': values['password'],
        },
        if (extra.isNotEmpty) 'advanced': extra,
      };
      Navigator.pop(context, site);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial == null ? '添加站点' : '编辑站点'),
    content: SizedBox(
      width: 570,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: kind,
              decoration: const InputDecoration(labelText: '接入类型'),
              items: [
                for (final e in types.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (k) {
                if (k != null) setState(() => kind = k);
              },
            ),
            gap,
            Row(
              children: [
                Expanded(child: entry('name', '站点名称')),
                gap,
                Expanded(child: entry('group', '搜索分组')),
              ],
            ),
            entry(
              'api',
              kind == 'alist' ? '服务根地址' : '接口地址',
              hint: 'https://example.com',
            ),
            if (kind == 'alist') ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: version,
                      decoration: const InputDecoration(labelText: '服务版本'),
                      items: [
                        for (final v in ['auto', '3', '2'])
                          DropdownMenuItem(
                            value: v,
                            child: Text(v == 'auto' ? '自动识别' : 'v$v'),
                          ),
                      ],
                      onChanged: (v) => setState(() => version = v ?? 'auto'),
                    ),
                  ),
                  gap,
                  Expanded(child: entry('root', '根目录', hint: '/Movies')),
                ],
              ),
              entry('token', '访问令牌（可选）', password: true),
              entry('password', '目录密码（可选）', password: true),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: label('允许搜索'),
              value: searchable,
              onChanged: (v) => setState(() => searchable = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: label('在首页展示'),
              value: home,
              onChanged: (v) => setState(() => home = v),
            ),
            const SizedBox(height: 10),
            if (kind == 'rule') ...[
              btn('从本机读取规则', pickRule, icon: Icons.folder_open_outlined),
              const SizedBox(height: 10),
            ],
            entry(
              'advanced',
              kind == 'rule' ? '规则内容或带 ext 的 JSON 配置' : '附加 JSON 配置（可选）',
              hint: kind == 'rule'
                  ? '{"ext":{"list":"li","link":"a"}}'
                  : '{"headers":{"User-Agent":"…"}}',
              lines: 4,
            ),
            label(
              '仅添加有权访问的服务。令牌和目录密码以明文保存在本机，更换服务来源时会清空。',
              size: 12,
              color: grey,
            ),
            if (error.isNotEmpty) label(error, color: Colors.deepOrange),
          ],
        ),
      ),
    ),
    actions: [
      btn('取消', () => Navigator.pop(context)),
      btn('保存站点', save, primary: true),
    ],
  );
}

class _LibraryFolder extends StatefulWidget {
  final J site;
  final String path;
  const _LibraryFolder(this.site, this.path);
  @override
  State<_LibraryFolder> createState() => _LibraryFolderState();
}

class _LibraryFolderState extends State<_LibraryFolder> {
  int pg = 1;
  final scope = RequestScope();
  late Future<J> request = read();
  Future<J> read({bool force = false}) => box.fetch(
    widget.site,
    t: widget.path,
    pg: pg,
    scope: scope,
    force: force,
  );
  @override
  void dispose() {
    scope.cancel();
    super.dispose();
  }

  void next(int n) => setState(() {
    pg = n;
    request = read();
  });
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.maybePop(context),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
          Navigator.maybePop(context),
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        appBar: AppBar(
          title: label(
            '${widget.site['name']}  /  ${widget.path}',
            size: 17,
            bold: true,
            max: 1,
          ),
          actions: [
            IconButton(
              tooltip: '刷新目录',
              icon: const Icon(Icons.refresh_outlined),
              onPressed: () => setState(() => request = read(force: true)),
            ),
          ],
        ),
        body: FutureBuilder(
          future: request,
          builder: (c, snap) {
            if (snap.connectionState != ConnectionState.done) return waiting();
            if (snap.hasError) {
              return empty(
                friendly(snap.error!),
                () => setState(() => request = read(force: true)),
              );
            }
            final entries = maps(snap.data?['list']);
            final total = number(snap.data?['pagecount'], 1, max: 1000000);
            return page([
              if (total > 1)
                flow([
                  btn('上一页', pg > 1 ? () => next(pg - 1) : null),
                  label('$pg / $total'),
                  btn('下一页', pg < total ? () => next(pg + 1) : null),
                ]),
              if (entries.isEmpty) empty('此页暂无子目录或可播放文件'),
              for (final entry in entries)
                ListTile(
                  leading: Icon(
                    entry['folder'] == true
                        ? Icons.folder_rounded
                        : Icons.movie_outlined,
                    color: blue,
                  ),
                  title: label(title(entry), max: 1, size: 14),
                  trailing: label(entry['vod_remarks'], color: grey, size: 12),
                  onTap: () => detail(context, entry),
                ),
            ]);
          },
        ),
      ),
    ),
  );
}
