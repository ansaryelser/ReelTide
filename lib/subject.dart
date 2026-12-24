part of 'main.dart';

class _SubjectDialog extends StatefulWidget {
  final J subject;
  final SearchRange range;
  final String anchor;
  const _SubjectDialog(this.subject, this.range, this.anchor);
  @override
  State<_SubjectDialog> createState() => _SubjectState();
}

class _SubjectState extends State<_SubjectDialog> {
  late final entry = widget.subject;
  late final sites = searchSites(box.enabled, widget.range, widget.anchor);
  final results = <String, List<J>>{};
  RequestScope? task;
  int done = 0, failures = 0;
  bool busy = false, stopped = false;
  @override
  void dispose() {
    task?.cancel();
    super.dispose();
  }

  Future<void> lookup() async {
    task?.cancel();
    final scope = task = RequestScope();
    setState(() {
      busy = true;
      stopped = false;
      done = failures = 0;
      results.clear();
    });
    await batch(sites, (site) async {
      if (scope.cancelled) return;
      try {
        final data = await box.fetch(site, wd: title(entry), scope: scope);
        if (scope.cancelled) return;
        results[site['uid']] = maps(data['list'])
            .where((v) => matchSubject(entry, v) != WorkMatch.different)
            .take(12)
            .toList();
      } catch (_) {
        if (!scope.cancelled) failures++;
      } finally {
        if (mounted && !scope.cancelled) setState(() => done++);
      }
    });
    if (mounted && task == scope) setState(() => busy = false);
  }

  void open(J item, {bool tentative = false}) {
    task?.cancel();
    Navigator.pop(context, {
      ...item,
      for (final key in [
        'vod_content',
        'vod_pic',
        'backdrop',
        'vod_actor',
        'vod_director',
        'vod_score',
        'vod_area',
        'vod_total',
      ])
        if (!tentative && str(item[key]).isEmpty && str(entry[key]).isNotEmpty)
          key: entry[key],
      if (!tentative) '_subject': entry,
    });
  }

  Widget result(J item, bool tentative) {
    final choices = maps(item['alternates']);
    final message = [
      item['vod_year'],
      item['type_name'],
      if (str(item['vod_season']).isNotEmpty) '第 ${item["vod_season"]} 季',
      if (choices.length > 1) '${choices.length} 个站点' else item['site']['name'],
    ].map(str).where((s) => s.isNotEmpty).join('  ·  ');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(
        tentative ? Icons.help_outline : Icons.check_circle_outline,
        color: tentative ? amber : blue,
      ),
      title: label(title(item), bold: true, max: 1),
      subtitle: label(message, max: 1, color: grey, size: 12),
      trailing: btn(
        tentative ? '单独查看' : '查看线路',
        () => open(item, tentative: tentative),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = [for (final s in sites) ...?results[s['uid']]];
    final matches = mergeVideos(
      found.where((v) => matchSubject(entry, v) == WorkMatch.confirmed),
    );
    final unverified = found.where(
      (v) => matchSubject(entry, v) == WorkMatch.tentative,
    );
    final rating = scoreOf(entry);
    final meta = [
      entry['vod_year'],
      entry['type_name'],
      entry['vod_area'],
      if (str(entry['vod_season']).isNotEmpty) '第 ${entry["vod_season"]} 季',
      if (rating > 0) '★ ${rating.toStringAsFixed(1)}',
    ].map(str).where((s) => s.isNotEmpty).join('   ·   ');
    return Dialog(
      clipBehavior: Clip.antiAlias,
      backgroundColor: surface,
      child: SizedBox(
        width: 744,
        height: 640,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 105, height: 154, child: poster(entry)),
                      gap,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            titleArt(title(entry), size: 26),
                            const SizedBox(height: 6),
                            label(meta, color: amber, bold: true),
                            if (str(entry['vod_director']).isNotEmpty)
                              label('导演  ${entry["vod_director"]}', max: 1),
                            if (str(entry['vod_actor']).isNotEmpty)
                              label(
                                '主演  ${entry["vod_actor"]}',
                                color: grey,
                                max: 2,
                              ),
                            if (str(entry['vod_content']).isNotEmpty) ...[
                              const SizedBox(height: 8),
                              label(entry['vod_content'], max: 4),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  gap,
                  if (busy)
                    LinearProgressIndicator(
                      value: sites.isEmpty ? 0 : done / sites.length,
                      minHeight: 2,
                    ),
                  if (task != null) ...[
                    label(
                      '${stopped ? "已停止 · " : ""}已查 $done / ${sites.length} 个站点   ·   ${matches.length} 个匹配${failures > 0 ? "   ·   $failures 个请求失败" : ""}',
                      color: grey,
                      size: 12,
                    ),
                    for (final v in matches) result(v, false),
                    if (unverified.isNotEmpty) ...[
                      gap,
                      label('年份或季数不完整，以下结果需确认版本', color: amber),
                      for (final v in unverified) result(v, true),
                    ],
                    if (!busy && found.isEmpty) empty('没有找到可核对的版本，可调整搜索范围后再试'),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: edge),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
              child: Row(
                children: [
                  Expanded(
                    child: label(
                      sites.isEmpty
                          ? '当前范围没有可搜索的站点'
                          : '${widget.range.label} · 将片名发给 ${sites.length} 个可搜索站点',
                      size: 12,
                      max: 2,
                      color: grey,
                    ),
                  ),
                  gap,
                  btn('关闭', () => Navigator.pop(context)),
                  gap,
                  if (busy)
                    btn('停止查找', () {
                      task?.cancel();
                      setState(() {
                        busy = false;
                        stopped = true;
                      });
                    })
                  else
                    btn(
                      task == null ? '查找播放源' : '重新查找',
                      sites.isEmpty ? null : lookup,
                      icon: Icons.manage_search,
                      primary: true,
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
