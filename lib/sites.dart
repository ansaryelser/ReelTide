part of 'main.dart';

class Sites extends StatefulWidget {
  final VoidCallback refresh;
  const Sites(this.refresh, {super.key});
  @override
  State<Sites> createState() => _Sites();
}

class _Sites extends State<Sites> {
  final results = <String, ({bool ok, int ms, String message})>{};
  final testing = <String>{};
  RequestScope tasks = RequestScope();
  final scroll = ScrollController();
  final field = TextEditingController();
  String filter = '', mode = '全部';
  bool busy = false, fastest = false;
  int run = 0, done = 0, total = 0;
  @override
  void dispose() {
    run++;
    tasks.cancel();
    field.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> probe(J s, int id) async {
    final key = str(s['uid']);
    if (!mounted || id != run || testing.contains(key)) return;
    setState(() => testing.add(key));
    final t = Stopwatch()..start();
    try {
      final res = await box.fetch(
        s,
        wd: classify(s) == SiteKind.html && !off(s['searchable']) ? '电影' : '',
        scope: tasks,
        allowDisabled: true,
        force: true,
      );
      final count = maps(res['list']).length;
      if (id != run) return;
      results[key] = (
        ok: count > 0,
        ms: t.elapsedMilliseconds,
        message: count > 0 ? '$count 条影片' : '未匹配到影片',
      );
    } catch (e) {
      if (id == run) {
        results[key] = (
          ok: false,
          ms: t.elapsedMilliseconds,
          message: friendly(e),
        );
      }
    } finally {
      if (mounted && id == run) {
        setState(() {
          testing.remove(key);
          if (busy) done++;
        });
      }
    }
  }

  Future<void> check(List<J> list) async {
    final id = ++run;
    setState(() {
      busy = true;
      total = list.length;
      done = 0;
    });
    await batch(list, (s) => probe(s, id));
    if (mounted && id == run) {
      setState(() => busy = false);
      toast('已完成 $done 个站点的测试');
    }
  }

  void stop() {
    run++;
    tasks.cancel();
    tasks = RequestScope();
    setState(() {
      busy = false;
      testing.clear();
    });
  }

  Future<void> configure([J? site]) async {
    final result = await showDialog<J>(
      context: context,
      builder: (_) => _SourceForm(site),
    );
    if (!mounted || result == null) return;
    final before = box.data['mySites'];
    final entries = maps(before)..removeWhere((e) => e['key'] == result['key']);
    box.data['mySites'] = [result, ...entries];
    if (!saveChanges()) {
      box.data['mySites'] = before;
      return;
    }
    widget.refresh();
    if (site != null) results.remove(site['uid']);
    setState(() {});
  }

  Future<void> removeSite(J site) async {
    if (!await confirm(context, '移除自定义站点「${site['name']}」？') || !mounted) {
      return;
    }
    final before = box.data['mySites'];
    box.data['mySites'] = maps(before)
      ..removeWhere((s) => s['key'] == site['key']);
    if (!saveChanges()) {
      box.data['mySites'] = before;
      return;
    }
    widget.refresh();
    results.remove(site['uid']);
    setState(() {});
  }

  void browse(J site) {
    if (classify(site) == SiteKind.alist) {
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _LibraryFolder(site, str(site['root'])),
        ),
      );
    } else {
      context.findAncestorStateOfType<_Shell>()?.go(1, site: site['uid']);
    }
  }

  void change(J s, bool on) {
    final before = box.data['disabled'];
    final set = <String>{...(before as List? ?? []).whereType<String>()};
    if (on) {
      set.remove(s['uid']);
    } else {
      set.add(s['uid']);
    }
    box.data['disabled'] = set.toList();
    if (!saveChanges()) {
      box.data['disabled'] = before;
      return;
    }
    widget.refresh();
    setState(() {});
  }

  void top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final list = box.sites;
    final active = box.enabled.map((s) => s['uid']).toSet();
    final browsable = box.cms.map((s) => s['uid']).toSet();
    final filtered = list.where((s) {
      final id = s['uid'];
      if (!'${s['name']} ${s['api']}'.toLowerCase().contains(filter)) {
        return false;
      }
      return switch (mode) {
        '已启用' => active.contains(id),
        '已停用' => !active.contains(id),
        '异常' => results[id]?.ok == false,
        _ => true,
      };
    }).toList();
    if (fastest) {
      int latency(J s) {
        final r = results[s['uid']];
        return r == null || !r.ok ? 999999 : r.ms;
      }

      filtered.sort((a, b) => latency(a).compareTo(latency(b)));
    }
    final targets = filtered.where((s) => siteIssue(s) == null).toList();
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: heading(
                  '影视源',
                  '${active.length} 个启用  ·  ${list.length} 个站点  ·  ${results.values.where((r) => r.ok).length} 个测试正常',
                ),
              ),
              btn('添加站点', busy ? null : () => configure(), icon: Icons.add),
              gap,
              if (busy)
                btn(
                  '停止  $done / $total',
                  stop,
                  icon: Icons.stop_circle_outlined,
                )
              else
                btn(
                  mode == '全部' && filter.isEmpty ? '测试全部' : '测试当前列表',
                  targets.isEmpty || testing.isNotEmpty
                      ? null
                      : () => check(targets),
                  icon: Icons.speed_rounded,
                  primary: true,
                ),
            ],
          ),
          flow([
            SizedBox(
              width: 210,
              child: TextField(
                controller: field,
                decoration: InputDecoration(
                  hintText: '搜索名称或地址',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: filter.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          onPressed: () {
                            field.clear();
                            top();
                            setState(() => filter = '');
                          },
                          icon: const Icon(Icons.close, size: 15),
                        ),
                ),
                onChanged: (v) {
                  top();
                  setState(() => filter = v.trim().toLowerCase());
                },
              ),
            ),
            for (final value in ['全部', '已启用', '已停用', '异常'])
              tab(value, mode == value, () {
                top();
                setState(() => mode = value);
              }),
            FilterChip(
              label: const Text('按延迟排序'),
              selected: fastest,
              onSelected: (v) {
                top();
                setState(() => fastest = v);
              },
            ),
          ]),
          gap,
          if (busy) ...[
            LinearProgressIndicator(
              value: total == 0 ? 0 : done / total,
              minHeight: 2,
            ),
            gap,
          ],
          Expanded(
            child: filtered.isEmpty
                ? empty(list.isEmpty ? '请先在设置中添加或启用订阅' : '没有匹配的影视源')
                : ListView.separated(
                    controller: scroll,
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (c, i) {
                      final s = filtered[i];
                      final id = s['uid'];
                      final test = results[id];
                      final issue = siteIssue(s);
                      final supported = issue == null;
                      final message = !supported
                          ? issue
                          : testing.contains(id)
                          ? '正在请求…'
                          : test == null
                          ? '尚未测试'
                          : test.ok
                          ? '正常 · ${test.ms} ms · ${test.message}'
                          : '异常 · ${test.message}';
                      return panel(
                        Row(
                          children: [
                            Switch(
                              value: active.contains(id),
                              onChanged: supported ? (v) => change(s, v) : null,
                            ),
                            gap,
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  label(
                                    s['name'],
                                    bold: true,
                                    size: 15,
                                    max: 1,
                                  ),
                                  label(
                                    '${classify(s).label}  ·  ${shortEndpoint(s)}',
                                    color: grey,
                                    max: 1,
                                    size: 12,
                                  ),
                                  label(
                                    message,
                                    max: 2,
                                    color: test == null || testing.contains(id)
                                        ? grey
                                        : test.ok
                                        ? const Color(0xff158053)
                                        : Colors.deepOrange,
                                    size: 12,
                                  ),
                                ],
                              ),
                            ),
                            gap,
                            if ([
                              SiteKind.script,
                              SiteKind.rules,
                              SiteKind.paired,
                            ].contains(classify(s)))
                              IconButton(
                                tooltip: '配对服务',
                                onPressed: busy
                                    ? null
                                    : () => openDevices(
                                        context,
                                        widget.refresh,
                                        site: s,
                                      ),
                                icon: const Icon(
                                  Icons.devices_outlined,
                                  size: 19,
                                ),
                              ),
                            if (active.contains(id))
                              IconButton(
                                tooltip: '分步体检',
                                onPressed: busy
                                    ? null
                                    : () => openAudit(context, site: s),
                                icon: const Icon(
                                  Icons.monitor_heart_outlined,
                                  size: 19,
                                ),
                              ),
                            if (browsable.contains(id))
                              IconButton(
                                tooltip: '浏览此站',
                                onPressed: () => browse(s),
                                icon: const Icon(
                                  Icons.folder_open_rounded,
                                  size: 19,
                                ),
                              ),
                            if (s['manual'] == true)
                              PopupMenuButton<String>(
                                tooltip: '管理站点',
                                onSelected: (value) => value == 'edit'
                                    ? configure(s)
                                    : removeSite(s),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('编辑站点'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('移除站点'),
                                  ),
                                ],
                              ),
                            btn(
                              '测试',
                              supported && !busy && !testing.contains(id)
                                  ? () => probe(s, run)
                                  : null,
                            ),
                          ],
                        ),
                        pad: 14,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
