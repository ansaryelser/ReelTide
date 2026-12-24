part of 'main.dart';

Future<void> openAudit(BuildContext context, {J? site}) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => _AuditPage(str(site?['uid']))),
);

class _AuditPage extends StatefulWidget {
  final String initial;
  const _AuditPage(this.initial);
  @override
  State<_AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<_AuditPage> {
  final sessions = [for (final s in box.enabled) SiteAudit(box, s)];
  final query = TextEditingController(text: '电影');
  final scroll = ScrollController();
  late SiteAudit? selected =
      sessions.where((s) => s.site['uid'] == widget.initial).firstOrNull ??
      sessions.firstOrNull;
  bool decode = false, exceptions = false;
  RequestScope? active;
  int total = 0, done = 0;
  bool get busy => active != null;
  List<SiteAudit> get filtered =>
      exceptions ? sessions.where((s) => s.failed).toList() : sessions;

  @override
  void dispose() {
    active?.cancel();
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<FrameSize> readFrame(ResolvedMedia media, RequestScope scope) async {
    final frame = await decodeProbe(media, scope: scope);
    return (width: frame.width, height: frame.height);
  }

  Future<void> check(
    List<SiteAudit> list, {
    AuditStep? only,
    bool resume = false,
  }) async {
    if (busy || list.isEmpty) return;
    final scope = RequestScope();
    final term = query.text;
    setState(() {
      active = scope;
      total = list.length;
      done = 0;
    });
    final items = list.iterator;
    Future<void> worker() async {
      while (!scope.cancelled && items.moveNext()) {
        final session = items.current;
        await session.run(
          scope: scope,
          query: term,
          decoder: decode ? readFrame : null,
          only: only,
          resume: resume,
          changed: () {
            if (mounted) setState(() {});
          },
        );
        if (mounted && !scope.cancelled) setState(() => done++);
      }
    }

    try {
      // Serialize native decoder use even for a large batch.
      await Future.wait(
        List.generate(decode ? 1 : box.parallel.clamp(1, 4), (_) => worker()),
      );
    } finally {
      scope.cancel();
      if (mounted) setState(() => active = null);
    }
  }

  Future<void> export({bool copy = false}) async {
    final report = auditExport(sessions);
    try {
      if (copy) {
        await Clipboard.setData(ClipboardData(text: report));
      } else {
        final file = await FilePicker.platform.saveFile(
          dialogTitle: '导出匿名体检报告',
          fileName:
              'ReelTide-check-${DateTime.now().millisecondsSinceEpoch}.json',
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (file == null) return;
        final target = File(file);
        if (await target.exists()) {
          toast('文件已存在，请选择新名称');
          return;
        }
        await target.create(exclusive: true);
        await target.writeAsString(report, flush: true);
      }
      if (mounted) toast(copy ? '已复制匿名诊断结果' : '已导出匿名诊断结果');
    } catch (_) {
      if (mounted) toast('导出未完成，请检查权限后重试');
    }
  }

  final expanded = <AuditStep>{};
  void select(SiteAudit? s) {
    setState(() {
      selected = s;
      expanded.clear();
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Color color(AuditState state) => switch (state) {
    AuditState.failed =>
      night ? const Color(0xffff9e87) : const Color(0xffb84020),
    AuditState.ok => night ? const Color(0xff66dbad) : const Color(0xff08754d),
    AuditState.running => blue,
    _ => grey,
  };
  Widget dot(AuditState state) => Icon(
    switch (state) {
      AuditState.failed => Icons.error_outline,
      AuditState.ok => Icons.check_circle_outline,
      AuditState.running => Icons.timelapse,
      AuditState.skipped => Icons.remove_circle_outline,
      AuditState.cancelled => Icons.stop_circle_outlined,
      _ => Icons.circle_outlined,
    },
    color: color(state),
    size: 18,
  );

  Widget stage(SiteAudit site, AuditStep step) {
    final result = site.result(step);
    final state = result.state;
    final ready = state != AuditState.pending && state != AuditState.running;
    final open = expanded.contains(step);
    final showTrace = ready && result.requests.isNotEmpty;
    final showTime = ready && state != AuditState.skipped;
    final message = result.message.isEmpty ? step.hint : result.message;
    final fraction = site.totalMs > 0
        ? (result.ms / site.totalMs).clamp(0.0, 1.0)
        : 0.0;
    final traceButton = TextButton(
      onPressed: () {
        setState(() {
          if (!expanded.add(step)) expanded.remove(step);
        });
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          label(
            '请求与响应 · ${result.requests.length}',
            color: open ? blue : grey,
            size: 12,
          ),
          const SizedBox(width: 3),
          Icon(
            open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            size: 17,
            color: open ? blue : grey,
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: panel(
        LayoutBuilder(
          builder: (c, b) {
            final inline = b.maxWidth > 585, meter = b.maxWidth > 725;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const SizedBox(width: 5),
                    dot(state),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 78,
                      child: label(step.label, size: 14, bold: true),
                    ),
                    Expanded(
                      child: Tooltip(
                        message: message,
                        child: label(
                          message,
                          max: 2,
                          color: state == AuditState.ok ? ink : color(state),
                        ),
                      ),
                    ),
                    if (inline && showTrace) traceButton,
                    if (showTime) ...[
                      const SizedBox(width: 8),
                      if (meter)
                        SizedBox(
                          width: 80,
                          child: Tooltip(
                            message:
                                '占本站体检耗时 ${(fraction * 100).toStringAsFixed(1)}%',
                            child: LinearProgressIndicator(
                              value: fraction,
                              minHeight: 5,
                              borderRadius: BorderRadius.circular(4),
                              color: state == AuditState.failed
                                  ? color(state)
                                  : blue,
                              backgroundColor: subtle,
                            ),
                          ),
                        ),
                      SizedBox(
                        width: 74,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: label(
                            '${result.ms} ms',
                            color: grey,
                            size: 12,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: '重试${step.label}',
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      onPressed: busy || step == AuditStep.decode && !decode
                          ? null
                          : () => check([site], only: step),
                    ),
                  ],
                ),
                if (!inline && showTrace)
                  Align(alignment: Alignment.centerLeft, child: traceButton),
                if (open && showTrace)
                  Container(
                    margin: const EdgeInsets.only(
                      left: 5,
                      right: 5,
                      top: 4,
                      bottom: 5,
                    ),
                    padding: const EdgeInsets.fromLTRB(12, 5, 12, 7),
                    decoration: BoxDecoration(
                      color: subtle,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final trace in result.requests)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: label(
                              '${trace.method}   →   ${trace.status == null ? "未收到响应" : "HTTP ${trace.status}   ·   ${trace.type}   ·   响应头 ${trace.latency} ms   ·   已读 ${trace.bytes} B"}',
                              size: 12,
                              color: ink,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        pad: 9,
      ),
    );
  }

  Widget listPane(List<SiteAudit> items) => SizedBox(
    width: 219,
    child: panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label('已启用 · ${sessions.length}', bold: true, size: 14),
          gap,
          Expanded(
            child: items.isEmpty
                ? empty('暂无异常')
                : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final s = items[index];
                      final state = s.running
                          ? AuditState.running
                          : s.failed
                          ? AuditState.failed
                          : s.result(AuditStep.transfer).state;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Material(
                          color: s == selected ? pale : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                          child: ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                            ),
                            title: label(
                              s.site['name'],
                              max: 1,
                              bold: s == selected,
                              color: s == selected ? blue : ink,
                            ),
                            subtitle: label(
                              s.running
                                  ? '检查中…'
                                  : s.results.isEmpty
                                  ? classify(s.site).label
                                  : '${s.results.values.where((r) => r.state == AuditState.ok).length} 项通过 · ${s.totalMs} ms',
                              color: grey,
                              size: 11,
                              max: 1,
                            ),
                            trailing: dot(state),
                            onTap: () => select(s),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      pad: 12,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final current = selected;
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final items = filtered;
    final failures = sessions.where((s) => s.failed).length;
    final canExport = !busy && sessions.any((s) => s.results.isNotEmpty);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '站点体检',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
        backgroundColor: backdrop,
        actions: [
          IconButton(
            tooltip: '复制匿名报告',
            onPressed: canExport ? () => export(copy: true) : null,
            icon: const Icon(Icons.copy_outlined, size: 19),
          ),
          const SizedBox(width: 6),
          btn(
            '导出匿名报告',
            canExport ? () => export() : null,
            icon: Icons.ios_share_rounded,
          ),
          gap,
        ],
      ),
      body: sessions.isEmpty
          ? empty('请先添加或启用影视源')
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  flow([
                    SizedBox(
                      width: 155,
                      child: TextField(
                        controller: query,
                        enabled: !busy,
                        maxLength: 60,
                        decoration: const InputDecoration(
                          labelText: '搜索样本（可留空）',
                          counterText: '',
                        ),
                      ),
                    ),
                    FilterChip(
                      label: const Text('静音解码'),
                      selected: decode,
                      onSelected: busy
                          ? null
                          : (v) => setState(() => decode = v),
                    ),
                    FilterChip(
                      label: Text('仅异常 · $failures'),
                      selected: exceptions,
                      onSelected: busy
                          ? null
                          : (v) {
                              setState(() => exceptions = v);
                              if (!filtered.contains(selected)) {
                                select(filtered.firstOrNull);
                              }
                            },
                    ),
                    if (busy)
                      btn(
                        '停止   $done / $total',
                        active!.cancelled
                            ? null
                            : () {
                                active?.cancel();
                                setState(() {});
                              },
                        icon: Icons.stop_circle_outlined,
                      )
                    else ...[
                      btn(
                        exceptions ? '复测异常' : '体检全部',
                        items.isEmpty ? null : () => check(items),
                        icon: Icons.playlist_play,
                      ),
                      btn(
                        '体检本站',
                        current == null ? null : () => check([current]),
                        primary: true,
                        icon: Icons.play_arrow_rounded,
                      ),
                    ],
                  ]),
                  const SizedBox(height: 10),
                  if (busy)
                    LinearProgressIndicator(
                      value: total == 0 ? null : done / total,
                      minHeight: 2,
                    ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (wide) ...[listPane(items), gap],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!wide &&
                                  (current != null || items.isNotEmpty))
                                DropdownButton<SiteAudit>(
                                  isExpanded: true,
                                  value: current,
                                  hint: const Text('选择站点'),
                                  items: [
                                    for (final s in {...items, ?current})
                                      DropdownMenuItem(
                                        value: s,
                                        child: label(
                                          '${s.site["name"]}   ·   ${classify(s.site).label}',
                                          max: 1,
                                        ),
                                      ),
                                  ],
                                  onChanged: select,
                                ),
                              if (current == null)
                                Expanded(child: empty('当前没有异常站点'))
                              else ...[
                                if (wide)
                                  Row(
                                    children: [
                                      Expanded(
                                        child: label(
                                          '${current.site["name"]}   ·   ${classify(current.site).label}',
                                          max: 1,
                                          bold: true,
                                          size: 17,
                                        ),
                                      ),
                                      label(
                                        '单集抽样 · ${current.totalMs} ms',
                                        color: grey,
                                        size: 12,
                                      ),
                                    ],
                                  ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: ListView(
                                    controller: scroll,
                                    children: [
                                      label(
                                        '检查会访问所选站点和样本媒体，不写入历史。报告省略站名、地址、请求头和原文。',
                                        size: 12,
                                        color: grey,
                                      ),
                                      const SizedBox(height: 10),
                                      for (final step in AuditStep.values)
                                        stage(current, step),
                                      if (!busy &&
                                          current.results.isNotEmpty &&
                                          AuditStep.values.any(
                                            (step) =>
                                                [
                                                  AuditState.pending,
                                                  AuditState.cancelled,
                                                ].contains(
                                                  current.result(step).state,
                                                ),
                                          ))
                                        btn(
                                          '继续未完成的检查',
                                          () => check([current], resume: true),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
