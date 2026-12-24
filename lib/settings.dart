part of 'main.dart';

class Settings extends StatefulWidget {
  final VoidCallback refresh;
  const Settings(this.refresh, {super.key});
  @override
  State<Settings> createState() => _Settings();
}

class _Settings extends State<Settings> {
  final path = TextEditingController(), alias = TextEditingController();
  final fields = {
    for (final e in {
      'parallel': '6',
      'timeout': '15',
      'ua': defaultAgent,
      'intro': '0',
      'subtitleApi': '',
      'commentApi': '',
      'outro': '0',
      'external': '',
      'endpoint': '',
      'model': '',
      'token': '',
    }.entries)
      e.key: TextEditingController(text: str(box.data[e.key] ?? e.value)),
  };
  static const sections = ['配置源', '通用与播放', 'AI 看点', '数据与缓存'];
  final scroll = ScrollController();
  String? old;
  RequestScope? syncing;
  int section = 0;
  bool busy = false, dirty = false;
  late String aiOrigin = originOf(str(box.data['endpoint']));
  String originOf(String raw) => web(raw) ? Uri.parse(raw).origin : '';
  void changeEndpoint(String value) {
    final next = originOf(value.trim());
    if (next == aiOrigin) return;
    aiOrigin = next;
    final token = fields['token']!;
    if (token.text.isNotEmpty) {
      token.clear();
      toast('接口来源已更换，请重新填写 API Key');
    }
  }

  @override
  void initState() {
    super.initState();
    for (final c in fields.values) {
      c.addListener(changed);
    }
  }

  void changed() {
    if (!dirty && mounted) setState(() => dirty = true);
  }

  @override
  void dispose() {
    syncing?.cancel();
    for (final c in [path, alias, ...fields.values]) {
      c.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  void top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void edit(J? s) {
    setState(() {
      old = s?['path'];
      path.text = str(old);
      alias.text = str(s?['alias']);
    });
    top();
  }

  Future<void> pick(TextEditingController target, String ext) async {
    try {
      final f = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: [ext],
      );
      if (mounted && f != null && f.files.single.path != null) {
        target.text = f.files.single.path!;
      }
    } catch (e) {
      toast('选择文件失败 · ${friendly(e)}');
    }
  }

  Future<void> sync(String addr, {bool form = false}) async {
    if (busy) return;
    if (addr.isEmpty) {
      toast('请填写订阅地址或选择配置文件');
      return;
    }
    if (form && old != addr && box.sources.any((s) => s['path'] == addr)) {
      toast('该地址已存在，请使用同步或编辑');
      return;
    }
    if (addr != bundled && !web(addr) && !File(addr).isAbsolute) {
      toast('请提供 HTTP(S) 网址或本地绝对路径');
      return;
    }
    final scope = syncing = RequestScope();
    setState(() => busy = true);
    try {
      await box.sync(
        addr,
        old: form
            ? old
            : addr == bundled && !box.sources.any((s) => s['path'] == addr)
            ? null
            : addr,
        alias: form ? alias.text.trim() : null,
        scope: scope,
      );
      if (!mounted) return;
      if (form) edit(null);
      widget.refresh();
      toast('已更新配置源');
    } on RequestCancelled {
      if (mounted) toast('已取消同步，保留原配置');
    } catch (e) {
      if (mounted) toast('同步失败，已保留原配置 · ${friendly(e)}');
    } finally {
      scope.cancel();
      syncing = null;
      if (mounted) setState(() => busy = false);
    }
  }

  void changeSource(J source, {bool? enabled}) {
    final before = box.sources;
    final list = [
      for (final current in before)
        if (current['path'] != source['path'])
          current
        else if (enabled != null)
          {...current, 'enabled': enabled},
    ];
    box.data['sources'] = list;
    if (!saveChanges()) {
      box.data['sources'] = before;
      return;
    }
    if (enabled == null && source['path'] == old) edit(null);
    widget.refresh();
    setState(() {});
  }

  Widget field(
    String k,
    String hint, {
    String? help,
    String? placeholder,
    Widget? suffix,
  }) => TextField(
    controller: fields[k],
    onChanged: k == 'endpoint' ? changeEndpoint : null,
    autocorrect: k != 'token',
    enableSuggestions: k != 'token',
    obscureText: k == 'token',
    style: const TextStyle(fontSize: 14),
    decoration: InputDecoration(
      labelText: hint,
      helperText: help,
      hintText: placeholder,
      suffixIcon: suffix,
    ),
  );
  Widget toggle(String k, String title, {bool initial = true}) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: label(title, size: 14),
        value: box.data[k] is bool ? box.data[k] : initial,
        onChanged: (v) {
          final old = box.data[k];
          box.data[k] = v;
          if (!saveChanges()) {
            box.data[k] = old;
            return;
          }
          setState(() {});
          widget.refresh();
        },
      );
  void save() {
    final n = int.tryParse(fields['parallel']!.text.trim()),
        t = int.tryParse(fields['timeout']!.text.trim());
    if (n == null || n < 1 || n > 32 || t == null || t < 1 || t > 120) {
      setState(() => section = 1);
      toast('并发数须为 1–32，超时须为 1–120 秒');
      return;
    }
    for (final k in ['intro', 'outro']) {
      final value = int.tryParse(fields[k]!.text.trim());
      if (value == null || value < 0 || value > 600) {
        setState(() => section = 1);
        toast('片头和片尾应为 0–600 秒');
        return;
      }
    }
    for (final k in ['subtitleApi', 'commentApi']) {
      final value = fields[k]!.text.trim();
      if (value.isNotEmpty && !web(value)) {
        setState(() => section = 1);
        toast('字幕与弹幕接口须为 HTTP(S) 地址');
        return;
      }
    }
    final endpoint = fields['endpoint']!.text.trim();
    if (endpoint.isNotEmpty &&
        (!web(endpoint) || fields['model']!.text.trim().isEmpty)) {
      setState(() => section = 2);
      toast('请填写完整的接口地址和模型名称');
      return;
    }
    final external = fields['external']!.text.trim();
    if (external.isNotEmpty &&
        (!external.toLowerCase().endsWith('.exe') ||
            !File(external).existsSync())) {
      setState(() => section = 1);
      toast('请选择存在的 EXE 播放程序');
      return;
    }
    if (fields['ua']!.text.codeUnits.any((c) => c < 32 || c > 255)) {
      setState(() => section = 1);
      toast('User-Agent 含不支持的字符');
      return;
    }
    final before = box.data;
    box.data = {
      ...before,
      for (final e in fields.entries) e.key: e.value.text.trim(),
      'parallel': n,
      'timeout': t,
    };
    if (!saveChanges()) {
      box.data = before;
      return;
    }
    setState(() => dirty = false);
    widget.refresh();
    toast('设置已保存');
  }

  String sourceLocation(String path) {
    if (path == bundled) return '本地 · 内置订阅';
    if (web(path)) return Uri.parse(path).origin;
    return '本地 · ${path.split(RegExp(r"[/\\]")).last}';
  }

  void showAccess(J source) {
    final warnings = source['warnings'] is List
        ? (source['warnings'] as List).whereType<String>().toList()
        : const <String>[];
    final enabled = source['enabled'] != false;
    final sites = enabled
        ? box.sites.where((s) => s['source'] == source['path']).toList()
        : maps(source['sites']);
    final disabled = box.data['disabled'];
    final skipped = disabled is List ? disabled.toSet() : const <Object?>{};
    final entries = <({String name, String info, bool ready})>[];
    for (final (i, site) in sites.indexed) {
      final kind = classify(site);
      final issue = siteIssue(site);
      final name = str(site['name']);
      final state = !enabled || skipped.contains(site['uid'])
          ? '已停用'
          : issue == null
          ? '已识别'
          : kind == SiteKind.script
          ? '待配对'
          : '暂不支持';
      entries.add((
        name: name.isEmpty || name.contains('://') ? '站点 ${i + 1}' : name,
        info: '$state · ${kind.label}${issue == null ? "" : " · $issue"}',
        ready: state == '已识别',
      ));
    }
    final items = [
      ...entries.where((e) => !e.ready),
      ...entries.where((e) => e.ready),
    ];
    final count = entries.where((e) => e.ready).length;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('订阅接入情况'),
        content: SizedBox(
          width: 540,
          height: 410,
          child: ListView.builder(
            itemCount: 1 + warnings.length + items.length,
            itemBuilder: (_, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: label(
                    '已识别 $count / ${sites.length} 个站点  ·  ${maps(source["lives"]).length} 个直播源  ·  ${maps(source["parses"]).length} 个解析接口\n仅检查配置，实际连通性请用「站点体检」。',
                    color: grey,
                  ),
                );
              }
              if (index <= warnings.length) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: label(warnings[index - 1], color: amber),
                );
              }
              final entry = items[index - 1 - warnings.length];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  entry.ready ? Icons.check_circle_outline : Icons.info_outline,
                  color: entry.ready ? blue : amber,
                ),
                title: label(entry.name, max: 1, bold: true, size: 14),
                subtitle: label(entry.info, color: grey),
              );
            },
          ),
        ),
        actions: [btn('关闭', () => Navigator.pop(ctx))],
      ),
    );
  }

  Widget subscription(J s) {
    final display = str(s['alias']).isEmpty ? str(s['name']) : str(s['alias']);
    return panel(
      Row(
        children: [
          Switch(
            value: s['enabled'] != false,
            onChanged: busy ? null : (v) => changeSource(s, enabled: v),
          ),
          gap,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(
                  display.isEmpty ? '未命名订阅' : display,
                  bold: true,
                  size: 14,
                  max: 1,
                ),
                label(sourceLocation(str(s['path'])), max: 1, color: grey),
                label(
                  '${maps(s["sites"]).length} 个站点  ·  ${maps(s["lives"]).length} 个直播源  ·  ${maps(s["parses"]).length} 个解析接口   ${s["updated"] ?? ""}',
                  color: grey,
                  size: 12,
                ),
                if (s['warnings'] is List)
                  label(
                    '${s['warnings'].length} 条导入提示，详见接入情况',
                    color: Colors.deepOrange,
                    size: 12,
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: '查看接入情况',
            onPressed: () => showAccess(s),
            icon: const Icon(Icons.fact_check_outlined, size: 20),
          ),
          IconButton(
            tooltip: busy ? '停止本次同步' : '同步',
            onPressed: busy ? syncing?.cancel : () => sync(s['path']),
            icon: Icon(
              busy ? Icons.stop_circle_outlined : Icons.sync,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: '编辑',
            onPressed: busy ? null : () => edit(s),
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
          IconButton(
            tooltip: '删除订阅',
            onPressed: busy
                ? null
                : () async {
                    if (await confirm(context, '从本机移除「$display」订阅？') &&
                        mounted) {
                      changeSource(s);
                    }
                  },
            icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
          ),
        ],
      ),
    );
  }

  List<Widget> config() => [
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label(old == null ? '添加订阅' : '编辑订阅', bold: true, size: 16),
          gap,
          Row(
            children: [
              SizedBox(
                width: 148,
                child: TextField(
                  controller: alias,
                  enabled: !busy,
                  decoration: const InputDecoration(hintText: '名称（可选）'),
                ),
              ),
              gap,
              Expanded(
                child: TextField(
                  controller: path,
                  enabled: !busy && old != bundled,
                  onSubmitted: (v) => sync(v.trim(), form: true),
                  decoration: const InputDecoration(
                    hintText: '订阅网址或本地 JSON 文件路径',
                  ),
                ),
              ),
            ],
          ),
          gap,
          flow([
            if (old != bundled)
              btn(
                '选择文件',
                busy ? null : () => pick(path, 'json'),
                icon: Icons.folder_open_outlined,
              ),
            btn(
              busy
                  ? '停止同步'
                  : old == null
                  ? '添加订阅'
                  : '保存修改',
              busy ? syncing?.cancel : () => sync(path.text.trim(), form: true),
              primary: true,
              icon: busy
                  ? Icons.stop_circle_outlined
                  : old == null
                  ? Icons.add
                  : Icons.check,
            ),
            if (old != null) btn('取消编辑', busy ? null : () => edit(null)),
            if (!box.sources.any((s) => s['path'] == bundled))
              btn('恢复内置订阅', busy ? null : () => sync(bundled)),
          ]),
          if (busy) ...[gap, const LinearProgressIndicator(minHeight: 2)],
        ],
      ),
      color: surface,
    ),
    gap,
    Row(
      children: [
        Expanded(
          child: label('我的订阅  ·  ${box.sources.length}', bold: true, size: 16),
        ),
        btn(
          '配对服务',
          busy ? null : () => openDevices(context, widget.refresh),
          icon: Icons.devices_outlined,
        ),
        const SizedBox(width: 10),
        btn(
          '站点体检',
          busy ? null : () => openAudit(context),
          icon: Icons.monitor_heart_outlined,
        ),
      ],
    ),
    gap,
    for (final s in box.sources) ...[subscription(s), gap],
    if (box.sources.isEmpty) empty('暂无订阅，可恢复内置订阅或导入自己的配置'),
  ];
  List<Widget> general() => [
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label('请求与搜索', bold: true, size: 16),
          gap,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: field('parallel', '并发请求数', help: '范围 1–32，默认 6')),
              gap,
              Expanded(
                child: field('timeout', '请求超时（秒）', help: '范围 1–120，默认 15'),
              ),
            ],
          ),
          gap,
          field(
            'ua',
            'User-Agent',
            suffix: IconButton(
              tooltip: '恢复默认',
              onPressed: () => fields['ua']!.text = defaultAgent,
              icon: const Icon(Icons.restore_rounded, size: 18),
            ),
          ),
          toggle('spotlight', '在首页显示轮播推荐'),
          toggle('filter', '搜索时隐藏解说、速看和预告'),
        ],
      ),
    ),
    gap,
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label('播放', bold: true, size: 16),
          gap,
          Row(
            children: [
              Expanded(
                child: field(
                  'external',
                  '外部播放器路径（可选）',
                  placeholder: r'C:\Program Files\VideoLAN\VLC\vlc.exe',
                ),
              ),
              gap,
              btn('选择程序', () => pick(fields['external']!, 'exe')),
            ],
          ),
          toggle('auto', '播放完成后自动进入下一集'),
          toggle('recover', '点播中断时重连并自动查找同一集'),
          toggle('adaptiveSpeed', '倍速播放持续丢帧时自动降速，稳定后恢复'),
          toggle('align', '换线时尝试按画面对齐进度（可能增加约 2 秒等待）', initial: false),
          toggle('preload', '连播时提前解析下一集地址'),
          toggle('skip', '跳过片头和片尾（片尾仅在可连播时生效）', initial: false),
          gap,
          Row(
            children: [
              Expanded(child: field('intro', '片头秒数', help: '0–600 秒')),
              gap,
              Expanded(child: field('outro', '片尾秒数', help: '0–600 秒')),
            ],
          ),
          gap,
          label('留空时会在常见安装目录中查找 VLC、PotPlayer 或 mpv。', color: grey),
        ],
      ),
    ),
    gap,
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label('字幕与弹幕匹配', size: 16, bold: true),
          gap,
          label(
            '可留空。支持 {title}、{episode}、{number}、{year}、{season}。仅点击在线匹配并确认后发送。',
            color: grey,
          ),
          gap,
          field('subtitleApi', '字幕接口模板'),
          gap,
          field('commentApi', '弹幕接口模板'),
        ],
      ),
    ),
  ];
  List<Widget> ai() => [
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label('OpenAI 兼容接口', bold: true, size: 16),
          gap,
          label('仅在点击「AI 看点」时发送片名和简介。API Key 以明文保存在本机，请勿分享数据文件。', color: grey),
          gap,
          field(
            'endpoint',
            '接口完整地址',
            placeholder: 'https://example.com/v1/chat/completions',
          ),
          gap,
          field('model', '模型名称'),
          gap,
          field('token', 'API Key'),
        ],
      ),
    ),
  ];
  List<Widget> storage() => [
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label('本地数据文件', bold: true, size: 16),
          gap,
          SelectableText(box.file.path),
          gap,
          btn('打开数据目录', () async {
            try {
              await Process.start('explorer.exe', [box.file.parent.path]);
            } catch (e) {
              toast(friendly(e));
            }
          }, icon: Icons.folder_open_outlined),
        ],
      ),
    ),
    gap,
    panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label('内存缓存', bold: true, size: 16),
          gap,
          label(
            '已缓存 ${box.cachedCount} 项接口响应，海报约 ${(PaintingBinding.instance.imageCache.currentSizeBytes / 1048576).toStringAsFixed(1)} MB。清理缓存会保留收藏、历史和订阅。',
            color: grey,
          ),
          gap,
          btn('清理缓存', () {
            PaintingBinding.instance.imageCache.clear();
            widget.refresh();
            setState(() {});
            toast('内存缓存已清理');
          }, icon: Icons.cleaning_services_outlined),
        ],
      ),
    ),
  ];
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: label('设置', bold: true, size: 24)),
                if (dirty) label('有未保存的更改', color: Colors.deepOrange),
                gap,
                if (dirty || section == 1 || section == 2)
                  btn('保存设置', save, primary: true, icon: Icons.check),
              ],
            ),
            gap,
            flow([
              for (final (i, title) in sections.indexed)
                tab(title, section == i, () {
                  top();
                  setState(() => section = i);
                }),
            ]),
          ],
        ),
      ),
      Expanded(
        child: page(switch (section) {
          0 => config(),
          1 => general(),
          2 => ai(),
          _ => storage(),
        }, controller: scroll),
      ),
    ],
  );
}
