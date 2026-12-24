part of 'main.dart';

class _LiveImport extends StatefulWidget {
  const _LiveImport();
  @override
  State<_LiveImport> createState() => _LiveImportState();
}

class _LiveImportState extends State<_LiveImport> {
  final name = TextEditingController(),
      address = TextEditingController(),
      epg = TextEditingController(),
      headers = TextEditingController();
  String headerOrigin = '';
  int kind = 0, edit = -1;
  bool busy = false, changed = false;
  RequestScope? request;
  String error = '';
  List<J> get entries => maps(box.data['liveLists']);
  @override
  void dispose() {
    request?.cancel();
    for (final c in [name, address, epg, headers]) {
      c.dispose();
    }
    super.dispose();
  }

  void reset([int i = -1]) {
    final item = i >= 0 ? entries[i] : <String, dynamic>{};
    setState(() {
      edit = i;
      name.text = str(item['name']);
      epg.text = str(item['epg']);
      kind = item.containsKey('text')
          ? 2
          : item.containsKey('file')
          ? 1
          : 0;
      address.text = str(item['url'] ?? item['file'] ?? item['text']);
      headerOrigin = kind == 0 && web(address.text)
          ? Uri.parse(address.text).origin
          : '';
      headers.text = item['headers'] is J ? jsonEncode(item['headers']) : '';
      error = '';
    });
  }

  bool write(List<J> items) {
    final old = box.data['liveLists'];
    box.data['liveLists'] = items;
    if (!saveChanges()) {
      box.data['liveLists'] = old;
      setState(() => error = '保存失败，请检查数据目录是否可写');
      return false;
    }
    changed = true;
    return true;
  }

  Future<void> add() async {
    final value = address.text.trim();
    final guide = epg.text.trim();
    if (value.isEmpty ||
        kind == 0 && !web(value) ||
        guide.isNotEmpty && !web(guide) && !File(guide).isAbsolute) {
      setState(() => error = '请填写有效的列表和节目单地址');
      return;
    }
    if (value.length > 16000000) {
      setState(() => error = '直播列表超过 16 MB');
      return;
    }
    Map<String, String> extra = const {};
    if (kind == 0 && headers.text.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(headers.text);
        extra = requestHeaders(decoded);
        if (decoded is! J ||
            decoded.length != extra.length ||
            decoded.values.any((v) => v is! String)) {
          throw const FormatException();
        }
      } on FormatException {
        setState(() => error = '请求头需为 JSON 对象，键和值均为文本，不能包含无效或受限字段');
        return;
      }
    }
    final draft = <String, dynamic>{
      if (extra.isNotEmpty) 'headers': extra,
      'name': name.text.trim().isEmpty
          ? '自定义列表 ${edit >= 0 ? edit + 1 : entries.length + 1}'
          : name.text.trim(),
      (['url', 'file', 'text'][kind]): value,
      if (guide.isNotEmpty) 'epg': guide,
    };
    setState(() {
      busy = true;
      error = '';
    });
    final scope = request = RequestScope();
    try {
      final dir = await box.broadcast(draft, userFile: true, scope: scope);
      if (!mounted || scope.cancelled) return;
      final items = entries;
      if (edit < 0) {
        items.add(draft);
      } else {
        items[edit] = draft;
      }
      if (write(items)) {
        toast('已识别 ${dir.stations.length} 个频道');
        reset();
      }
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick({bool guide = false}) async {
    try {
      final chosen = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: guide
            ? ['json', 'xml', 'xmltv', 'gz']
            : ['txt', 'm3u', 'm3u8'],
      );
      final file = chosen?.files.single;
      if (file == null || !mounted || file.path == null) return;
      (guide ? epg : address).text = file.path!;
      if (!guide && name.text.trim().isEmpty) name.text = file.name;
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('管理直播列表'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, item) in entries.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: label(item['name'], bold: true, max: 1),
                  subtitle: label(
                    item.containsKey('url')
                        ? '远程地址'
                        : item.containsKey('file')
                        ? '本地文件'
                        : '粘贴文本',
                    color: grey,
                  ),
                  onTap: busy ? null : () => reset(i),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '编辑列表',
                        onPressed: busy ? null : () => reset(i),
                        icon: const Icon(Icons.edit_outlined, size: 19),
                      ),
                      IconButton(
                        tooltip: '移除列表',
                        onPressed: busy
                            ? null
                            : () async {
                                if (await confirm(
                                      context,
                                      '从映潮移除「${item['name']}」？源文件将保留。',
                                    ) &&
                                    mounted) {
                                  if (write(entries..removeAt(i))) reset();
                                }
                              },
                        icon: const Icon(Icons.delete_outline, size: 19),
                      ),
                    ],
                  ),
                ),
              if (entries.isNotEmpty) Divider(color: edge),
              IgnorePointer(
                ignoring: busy,
                child: flow([
                  for (final (i, label) in ['远程地址', '本地文件', '粘贴文本'].indexed)
                    tab(label, kind == i, () {
                      if (i != kind) {
                        setState(() {
                          kind = i;
                          address.clear();
                          headerOrigin = '';
                          headers.clear();
                        });
                      }
                    }),
                ]),
              ),
              gap,
              TextField(
                controller: name,
                enabled: !busy,
                decoration: const InputDecoration(labelText: '列表名称（可选）'),
              ),
              gap,
              TextField(
                controller: address,
                enabled: !busy,
                maxLines: kind == 2 ? 4 : 1,
                onChanged: (raw) {
                  if (kind != 0) return;
                  final value = raw.trim();
                  final origin = web(value) ? Uri.parse(value).origin : '';
                  if (origin != headerOrigin) {
                    if (headers.text.isNotEmpty) {
                      headers.clear();
                      setState(() => error = '地址来源已更改，请重新填写请求头');
                    }
                    headerOrigin = origin;
                  }
                },
                decoration: InputDecoration(
                  labelText: kind == 0
                      ? '列表网址'
                      : kind == 1
                      ? '列表文件路径'
                      : 'M3U / 分组 TXT 内容',
                  suffixIcon: kind == 1
                      ? IconButton(
                          tooltip: '选择列表',
                          onPressed: busy ? null : () => pick(),
                          icon: const Icon(Icons.folder_open_outlined),
                        )
                      : null,
                ),
              ),
              gap,
              TextField(
                controller: epg,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: '节目单网址或文件（选填，支持 XMLTV / JSON）',
                  suffixIcon: IconButton(
                    tooltip: '选择节目单',
                    onPressed: busy ? null : () => pick(guide: true),
                    icon: const Icon(Icons.folder_open_outlined),
                  ),
                ),
              ),
              if (kind == 0) ...[
                gap,
                TextField(
                  controller: headers,
                  enabled: !busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: '请求头（选填，JSON）',
                    hintText: '{"User-Agent":"MyPlayer"}',
                    helperText: '自定义请求头以明文保存在本机。跨域时只沿用 User-Agent。',
                  ),
                ),
              ],
              const SizedBox(height: 9),
              label(
                '仅导入可信来源。列表内容和地址保存在本机。加载时会访问远程列表、台标和节目单。',
                color: grey,
                size: 12,
              ),
              if (busy) const LinearProgressIndicator(minHeight: 2),
              if (error.isNotEmpty)
                label(error, color: Colors.deepOrange, max: 3),
            ],
          ),
        ),
      ),
      actions: [
        if (edit >= 0) btn('放弃编辑', busy ? null : () => reset()),
        btn(
          busy ? '取消请求' : '完成',
          busy
              ? () => request?.cancel()
              : () => Navigator.pop(context, changed),
        ),
        btn(edit >= 0 ? '保存修改' : '添加列表', busy ? null : add, primary: true),
      ],
    ),
  );
}
