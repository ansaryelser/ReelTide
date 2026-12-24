import 'dart:async';
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' show AppExitResponse;
import 'dart:ui' as ui show Codec, ImmutableBuffer;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show compute, SynchronousFuture, mapEquals;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'brand.dart';
import 'core.dart';
import 'player_runtime.dart';

part 'setup.dart';
part 'artwork.dart';
part 'watch.dart';
part 'downloads.dart';
part 'cast_view.dart';
part 'player_view.dart';
part 'bullet_layer.dart';
part 'timed_text.dart';
part 'timeline.dart';
part 'settings.dart';
part 'cards.dart';
part 'shell.dart';
part 'discover.dart';
part 'ranking_page.dart';
part 'subject.dart';
part 'query.dart';
part 'detail.dart';
part 'live.dart';
part 'decode_probe.dart';
part 'live_import.dart';
part 'channel_panel.dart';
part 'sites.dart';
part 'audit_page.dart';
part 'devices.dart';
part 'source_form.dart';

final box = Box();
final messenger = GlobalKey<ScaffoldMessengerState>();
bool get night =>
    box.data['appearance'] == 'dark' ||
    box.data['appearance'] == 'system' &&
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark;
Color get blue => night ? const Color(0xff71d4ef) : const Color(0xff1063c4);
Color get ink => night ? const Color(0xfff4f2ea) : const Color(0xff182434);
Color get grey => night ? const Color(0xffa8b2b8) : const Color(0xff5f6d7e);
Color get edge => night ? const Color(0xff33393e) : const Color(0xffe1e7ef);
Color get pale => night ? const Color(0xff193946) : const Color(0xffe4f1ff);
Color get surface => night ? const Color(0xff1c2023) : Colors.white;
Color get backdrop => night ? const Color(0xff121416) : const Color(0xfffafbfd);
Color get subtle => night ? const Color(0xff24292c) : const Color(0xffeef2f7);
Color get amber => night ? const Color(0xffffca76) : const Color(0xffa15c0b);
const displayFont = 'SimSun';
const gap = SizedBox(height: 16, width: 16);
void toast(Object msg) => messenger.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(
    SnackBar(content: Text('$msg'), duration: const Duration(seconds: 3)),
  );
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runtime = PlayerRuntime(File(Platform.resolvedExecutable).parent);
  if (!runtime.ready) {
    runApp(PlayerSetup(runtime, startApplication));
    return;
  }
  await startApplication();
}

Future<String> registerPlayer() async {
  final version = await const MethodChannel(
    'reeltide/bootstrap',
  ).invokeMethod<String>('registerPlugins');
  MediaKit.ensureInitialized();
  return version?.split('+').first ?? '';
}

Future<void> startApplication() async {
  final String version;
  try {
    version = await registerPlayer();
  } catch (e) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: SelectableText(
              '播放组件无法启动，请将完整压缩包解压到新的可写目录后重试。\n$e',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
    return;
  }
  try {
    await box.init();
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SelectableText('读取本地配置失败，请检查 ${box.file.path}\n$e'),
          ),
        ),
      ),
    );
    return;
  }
  runApp(App(version: version));
}

class App extends StatefulWidget {
  const App({super.key, this.version = ''});
  final String version;
  @override
  State<App> createState() => _App();
}

class _App extends State<App> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await saves.cancelAll();
    return AppExitResponse.exit;
  }

  @override
  void didChangePlatformBrightness() {
    if (box.data['appearance'] == 'system') setState(() {});
  }

  void appearance(String value) {
    final previous = box.data['appearance'];
    box.data['appearance'] = value;
    if (!saveChanges()) {
      box.data['appearance'] = previous;
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '映潮 ReelTide',
    scaffoldMessengerKey: messenger,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      fontFamily: 'Microsoft YaHei UI',
      brightness: night ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: backdrop,
      focusColor: pale,
      tooltipTheme: const TooltipThemeData(
        waitDuration: Duration(milliseconds: 400),
      ),
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: blue,
            brightness: night ? Brightness.dark : Brightness.light,
          ).copyWith(
            primary: blue,
            surface: surface,
            onPrimary: night ? const Color(0xff10242e) : Colors.white,
            onSurface: ink,
            outline: edge,
          ),
      visualDensity: VisualDensity.compact,
      dividerColor: edge,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: subtle,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: blue, width: 1.4),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide.none,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
    ),
    home: Shell(version: widget.version),
  );
}

Widget label(
  Object? s, {
  double size = 13,
  Color? color,
  bool bold = false,
  int? max,
}) => Text(
  str(s),
  maxLines: max,
  overflow: max == null ? null : TextOverflow.ellipsis,
  style: TextStyle(
    fontSize: size,
    color: color ?? ink,
    fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
    height: 1.5,
  ),
);
Widget heading(String name, [String sub = '']) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    label(name, size: 24, bold: true),
    if (sub.isNotEmpty) label(sub, color: grey),
    gap,
  ],
);
Widget panel(Widget child, {Color? color, double pad = 16}) => Container(
  padding: EdgeInsets.all(pad),
  decoration: BoxDecoration(
    color: color ?? surface,
    border: Border.all(color: edge),
    borderRadius: BorderRadius.circular(13),
  ),
  child: child,
);
Widget flow(List<Widget> children) => Wrap(
  spacing: 8,
  runSpacing: 8,
  crossAxisAlignment: WrapCrossAlignment.center,
  children: children,
);
Widget btn(
  String name,
  VoidCallback? action, {
  bool primary = false,
  IconData? icon,
}) {
  final child = Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 6)],
      Flexible(
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13),
        ),
      ),
    ],
  );
  return primary
      ? FilledButton(onPressed: action, child: child)
      : OutlinedButton(onPressed: action, child: child);
}

Widget tab(String name, bool selected, VoidCallback action) => TextButton(
  style: TextButton.styleFrom(
    backgroundColor: selected ? pale : subtle,
    foregroundColor: selected ? blue : ink,
    padding: const EdgeInsets.symmetric(horizontal: 14),
  ),
  onPressed: action,
  child: Text(
    name,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 13),
  ),
);
Widget waiting() => const Padding(
  padding: EdgeInsets.all(30),
  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
);
Widget empty(String message, [VoidCallback? retry]) => Center(
  child: Padding(
    padding: const EdgeInsets.all(22),
    child: flow([
      Icon(Icons.info_outline, color: grey, size: 18),
      label(message, color: grey, max: 3),
      if (retry != null) btn('重试', retry),
    ]),
  ),
);
Widget poster(J v) {
  final url = str(v['vod_pic']);
  final placeholder = ColoredBox(
    color: pale,
    child: const Center(
      child: Icon(Icons.movie_outlined, color: Color(0xff9bb2db), size: 32),
    ),
  );
  return ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: web(url)
        ? Image(
            image: _art(url, 360, item: v),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
            frameBuilder: (_, child, frame, _) =>
                frame == null ? placeholder : child,
          )
        : placeholder,
  );
}

Future<void> detail(BuildContext context, J v) async {
  if (v['folder'] == true) {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _LibraryFolder(v['site'], str(v['vod_id'])),
      ),
    );
    if (context.mounted) {
      context.findAncestorStateOfType<_Shell>()?.updateLibrary();
    }
    return;
  }
  final shell = context.findAncestorStateOfType<_Shell>();
  final term = await Navigator.push<String>(
    context,
    MaterialPageRoute(builder: (_) => Detail(v)),
  );
  if (shell != null && shell.mounted) {
    shell.updateLibrary();
    if (term != null && term.isNotEmpty) shell.submit(term);
  }
}

Widget card(BuildContext context, J v, {VoidCallback? remove}) =>
    PosterCard(v, key: ValueKey(uid(v)), remove: remove);

bool saveChanges() {
  try {
    box.save();
    return true;
  } on FileSystemException catch (e) {
    toast(friendly(e));
    return false;
  }
}

Future<void> batch<T>(Iterable<T> items, Future<void> Function(T) work) async {
  final iter = items.iterator;
  Future<void> worker() async {
    while (iter.moveNext()) {
      await work(iter.current);
    }
  }

  await Future.wait(List.generate(box.parallel, (_) => worker()));
}

class Catalog extends StatefulWidget {
  final String? query;
  final String siteId, type;
  final SearchRange range;
  final String anchor;
  final bool reload;
  const Catalog({
    this.reload = false,
    this.range = SearchRange.all,
    this.anchor = '',
    this.query,
    this.siteId = '',
    this.type = '',
    super.key,
  });
  @override
  State<Catalog> createState() => _Catalog();
}

class _Catalog extends State<Catalog> {
  bool get search => widget.query != null;
  RequestScope? runScope;
  late final available = search
      ? searchSites(box.enabled, widget.range, widget.anchor)
      : box.cms;
  late String site = widget.siteId, t = widget.type;
  final results = <String, List<J>>{}, errors = <String, String>{};
  final trees = <String, Map<String, Map<String, String>>>{};
  String major = '', minor = '';
  Map<String, Set<String>> get combined {
    final out = <String, Set<String>>{};
    for (final s in available) {
      if (site.isNotEmpty && s['uid'] != site) continue;
      for (final e
          in trees[s['uid']]?.entries ??
              const <MapEntry<String, Map<String, String>>>[]) {
        (out[e.key] ??= <String>{}).addAll(e.value.keys);
      }
    }
    return out;
  }

  void choose(String group, String sub) {
    major = group;
    minor = sub;
    t = '';
    pg = 1;
    load();
  }

  int pg = 1, generation = 0, done = 0;
  final pages = <String, int>{};
  int get total => site.isEmpty
      ? pages.values.fold(1, (a, b) => a > b ? a : b)
      : pages[site] ?? 1;
  final scroll = ScrollController();
  late bool filter = box.data['filter'] != false;
  String sort = '综合';
  bool collapse = false;
  int revision = 0;
  (int, String, bool, String)? lastFilter;
  int hidden = 0;
  List<J> videos = const [];
  Timer? painting;
  @override
  void dispose() {
    painting?.cancel();
    generation++;
    runScope?.cancel();
    scroll.dispose();
    super.dispose();
  }

  bool busy = false;
  @override
  void initState() {
    super.initState();
    if (site.isNotEmpty && !available.any((v) => v['uid'] == site)) {
      site = t = '';
    }
    load(force: widget.reload);
  }

  Future<void> load({bool force = false, bool retry = false}) async {
    final run = ++generation;
    painting?.cancel();
    runScope?.cancel();
    final scope = runScope = RequestScope();
    if (search && widget.query!.isEmpty) return;
    final retryIds = errors.keys.toSet();
    final targets = available
        .where(
          (s) =>
              (search || site.isEmpty || s['uid'] == site) &&
              (!retry || retryIds.contains(s['uid'])),
        )
        .toList();
    if (scroll.hasClients && !retry) scroll.jumpTo(0);
    setState(() {
      if (!retry) {
        revision++;
        results.clear();
        if (!search || pg == 1 || force) pages.clear();
      }
      if (force && !retry) trees.clear();
      errors.clear();
      busy = true;
      done = retry ? available.length - targets.length : 0;
    });
    bool active() => mounted && run == generation;
    void repaint() {
      if (!active() || painting?.isActive == true) return;
      if (done == 1) setState(() {});
      painting = Timer(const Duration(milliseconds: 90), () {
        if (active() && busy) setState(() {});
      });
    }

    await batch(targets, (s) async {
      if (!active()) return;
      final id = str(s['uid']);
      Future<void> categories([J? result]) async {
        if (search || trees.containsKey(id)) return;
        var cats = maps(result?['class']);
        if (cats.isEmpty) {
          cats = maps(
            (await box.fetch(
              s,
              categories: true,
              force: force,
              scope: scope,
            ))['class'],
          );
        }
        if (!active()) return;
        final tree = categoryTree(cats);
        trees[id] = tree;
        if (t.isNotEmpty) {
          for (final e in tree.entries) {
            for (final sub in e.value.entries) {
              if (sub.value == t) {
                major = e.key;
                minor = sub.key;
              }
            }
          }
        }
      }

      try {
        if (search && !retry && !force && pg > (pages[id] ?? pg)) return;
        if (!search && minor.isNotEmpty && t.isEmpty) await categories();
        if (!active()) return;
        final category = trees[id]?[major]?[minor];
        if (!search && minor.isNotEmpty && t.isEmpty && category == null) {
          return;
        }
        final res = await box.fetch(
          s,
          wd: widget.query ?? '',
          pg: pg,
          t: category ?? t,
          scope: scope,
          force: force,
        );
        if (!active()) return;
        results[id] = maps(res['list']);
        revision++;
        pages[id] = number(res['pagecount'], 1, max: 10000000);
        if (!search && !trees.containsKey(id)) {
          if (results.length == 1) setState(() {});
          try {
            await categories(res);
          } catch (_) {
            // Leave the feed usable when a site doesn't offer category metadata.
          }
        }
      } catch (e) {
        if (active()) errors[id] = friendly(e);
      } finally {
        if (active()) {
          done++;
          repaint();
        }
      }
    });
    if (active()) {
      painting?.cancel();
      setState(() => busy = false);
    }
  }

  void selectSite(String id) {
    if (id == site) return;
    setState(() => site = id);
    final shell = context.findAncestorStateOfType<_Shell>();
    if (shell != null && id.isNotEmpty && shell.range == SearchRange.all) {
      shell.selectAnchor(id);
    }
    if (!search) {
      choose('', '');
      return;
    }
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void prepareResults() {
    final next = (revision, site, filter, sort);
    if (next == lastFilter) return;
    lastFilter = next;
    final items = [
      for (final s in available)
        if (site.isEmpty || s['uid'] == site) ...?results[s['uid']],
    ];
    hidden = filter && search ? items.where(extraClip).length : 0;
    videos = mergeVideos(
      hidden == 0 ? items : items.where((v) => !extraClip(v)),
      merge: site.isEmpty,
    );
    double rating(J v) => double.tryParse(str(v['vod_score'])) ?? 0;
    if (sort == '评分') videos.sort((a, b) => rating(b).compareTo(rating(a)));
    if (sort == '年份') {
      videos.sort((a, b) => str(b['vod_year']).compareTo(str(a['vod_year'])));
    }
  }

  @override
  Widget build(BuildContext context) {
    prepareResults();
    final groups = combined;
    final wide =
        MediaQuery.sizeOf(context).width >= 1120 && available.length > 3;
    final rail = wide && !collapse;
    final body = page([
      heading(
        search ? '聚合搜索' : '分类浏览',
        search
            ? '「${widget.query}」  ·  $done / ${available.length} 个站点已完成  ·  ${videos.length} 部影片'
            : '${videos.length} 部影片   ·   第 $pg 页',
      ),
      if (available.isEmpty)
        empty('暂无启用的影视源')
      else if (search && widget.query!.isEmpty)
        empty('在顶部输入片名并按回车搜索')
      else ...[
        if (!rail && available.length <= 7)
          flow([
            if (wide)
              IconButton(
                tooltip: '展开站点栏',
                onPressed: () => setState(() => collapse = false),
                icon: const Icon(Icons.view_sidebar_outlined),
              ),
            tab('全部站点', site.isEmpty, () => selectSite('')),
            for (final s in available)
              tab(
                '${s["name"]}${errors.containsKey(s["uid"])
                    ? " ×"
                    : search
                    ? "  ${results[s["uid"]]?.length ?? 0}"
                    : ""}',
                site == s['uid'],
                () => selectSite(s['uid']),
              ),
            IconButton(
              tooltip: '重新请求',
              onPressed: busy ? null : () => load(force: true),
              icon: const Icon(Icons.refresh, size: 19),
            ),
          ])
        else if (!rail)
          Row(
            children: [
              if (wide)
                IconButton(
                  tooltip: '展开站点栏',
                  onPressed: () => setState(() => collapse = false),
                  icon: const Icon(Icons.view_sidebar_outlined),
                ),
              Expanded(
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: site,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.layers_outlined),
                    labelText: '筛选站点',
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('全部站点')),
                    for (final s in available)
                      DropdownMenuItem(
                        value: str(s['uid']),
                        child: label(s['name'], max: 1),
                      ),
                  ],
                  onChanged: (v) => selectSite(v ?? ''),
                ),
              ),
              IconButton(
                tooltip: '重新请求',
                onPressed: busy ? null : () => load(force: true),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        if (!rail) gap,
        if (!search) ...[
          flow([
            tab('最近更新', major.isEmpty, () => choose('', '')),
            for (final e in groups.entries)
              tab(e.key, major == e.key, () => choose(e.key, e.value.first)),
          ]),
          if (major.isNotEmpty) gap,
          if (major.isNotEmpty)
            flow([
              for (final sub in groups[major] ?? <String>{})
                tab(sub, minor == sub, () => choose(major, sub)),
            ]),
          gap,
        ],
        flow([
          if (search)
            FilterChip(
              label: Text('隐藏解说与预告${hidden == 0 ? "" : "  $hidden"}'),
              selected: filter,
              onSelected: (v) => setState(() => filter = v),
            ),
          for (final v in ['综合', '评分', '年份'])
            tab(v, sort == v, () => setState(() => sort = v)),
          if (total > 1 || pg > 1) ...[
            IconButton(
              tooltip: '上一页',
              onPressed: pg > 1 && !busy
                  ? () {
                      pg--;
                      load();
                    }
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            label(pg > total ? '第 $pg 页' : '$pg / $total', color: grey),
            IconButton(
              tooltip: '下一页',
              onPressed: pg < total && !busy
                  ? () {
                      pg++;
                      load();
                    }
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ]),
        gap,
        if (busy) ...[
          Row(
            children: [
              const Expanded(child: LinearProgressIndicator(minHeight: 2)),
              gap,
              btn('停止请求', () {
                generation++;
                runScope?.cancel();
                setState(() => busy = false);
              }, icon: Icons.stop_circle_outlined),
            ],
          ),
          gap,
        ],
        if (errors.isNotEmpty)
          ExpansionTile(
            trailing: TextButton(
              onPressed: busy ? null : () => load(force: true, retry: true),
              child: const Text('重试失败站点'),
            ),
            title: label('${errors.length} 个站点请求失败', color: Colors.deepOrange),
            children: [
              for (final s in available)
                if (errors.containsKey(s['uid']))
                  ListTile(
                    title: label(s['name']),
                    subtitle: label(errors[s['uid']], max: 2),
                  ),
            ],
          ),
        if (!busy && search && pg > total && site.isNotEmpty)
          Center(
            child: flow([
              label('该站点共有 $total 页', color: grey),
              btn('返回第一页', () {
                pg = 1;
                load();
              }),
            ]),
          )
        else if (!busy && videos.isEmpty)
          empty(hidden > 0 ? '本页结果已被筛选隐藏，可关闭过滤后查看' : '本页暂无匹配结果')
        else if (videos.isNotEmpty)
          grid(videos),
        gap,
        if (total > 1 || pg > 1)
          Center(
            child: flow([
              btn(
                '上一页',
                pg > 1 && !busy
                    ? () {
                        pg--;
                        load();
                      }
                    : null,
              ),
              label(pg > total ? '第 $pg 页' : '$pg / $total'),
              btn(
                '下一页',
                pg < total && !busy
                    ? () {
                        pg++;
                        load();
                      }
                    : null,
              ),
            ]),
          ),
      ],
    ], controller: scroll);
    if (!rail) return body;
    return Row(
      children: [
        SizedBox(
          width: 174,
          child: ColoredBox(
            color: surface,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 4, 10),
                  child: Row(
                    children: [
                      Expanded(child: label('站点', size: 15, bold: true)),
                      IconButton(
                        tooltip: '重新请求',
                        onPressed: busy ? null : () => load(force: true),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                      ),
                      IconButton(
                        tooltip: '收起站点栏',
                        onPressed: () => setState(() => collapse = true),
                        icon: const Icon(Icons.last_page_rounded, size: 18),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    primary: false,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    itemCount: available.length + 1,
                    itemBuilder: (_, i) {
                      final s = i == 0 ? null : available[i - 1],
                          id = str(s?['uid']);
                      final name = s == null ? '全部站点' : str(s['name']);
                      return Tooltip(
                        message: name,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                          selected: site == id,
                          selectedTileColor: pale,
                          title: label(
                            name,
                            max: 1,
                            bold: site == id,
                            color: site == id ? blue : ink,
                          ),
                          trailing: errors.containsKey(id)
                              ? const Icon(
                                  Icons.error_outline,
                                  color: Colors.deepOrange,
                                  size: 16,
                                )
                              : results.containsKey(id)
                              ? label(
                                  results[id]!.length,
                                  color: grey,
                                  size: 12,
                                )
                              : null,
                          onTap: () => selectSite(id),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        VerticalDivider(color: edge, width: 1),
        Expanded(child: body),
      ],
    );
  }
}

class Library extends StatefulWidget {
  final bool recent;
  const Library(this.recent, {super.key});
  @override
  State<Library> createState() => _Library();
}

class _Library extends State<Library> {
  late bool recent = widget.recent;
  final query = TextEditingController();
  final controller = ScrollController();
  String q = '';
  @override
  void dispose() {
    controller.dispose();
    query.dispose();
    super.dispose();
  }

  void invalidate() {
    if (mounted) {
      setState(() {});
      context.findAncestorStateOfType<_Shell>()?.updateLibrary();
    }
  }

  void reset() {
    if (controller.hasClients) controller.jumpTo(0);
  }

  void choose(bool value) {
    reset();
    query.clear();
    setState(() {
      recent = value;
      q = '';
    });
  }

  void remove(String key, J v) {
    final items = maps(box.data[key]);
    final where = items.indexOf(v);
    try {
      box.record(key, v, remove: true);
    } on FileSystemException catch (e) {
      toast(friendly(e));
      return;
    }
    invalidate();
    final shell = context.findAncestorStateOfType<_Shell>();
    final notify = ScaffoldMessenger.of(context);
    notify.clearSnackBars();
    notify.showSnackBar(
      SnackBar(
        content: Text(
          '已移除「${title(v)}」',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (box.find(key, v) != null) return;
            final after = maps(box.data[key]);
            after.insert(where.clamp(0, after.length), v);
            final old = box.data[key];
            box.data[key] = key == 'history' ? after.take(300).toList() : after;
            if (!saveChanges()) box.data[key] = old;
            if (mounted) setState(() {});
            if (shell?.mounted == true) shell!.updateLibrary();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final key = recent ? 'history' : 'favorites';
    final items = maps(box.data[key]);
    final videos = items.where((v) => titleIndex.matches(title(v), q)).toList();
    return page([
      heading(
        '收藏与历史',
        '${maps(box.data["favorites"]).length} 部收藏   ·   ${maps(box.data["history"]).length} 条观看记录',
      ),
      flow([
        tab('我的收藏', !recent, () => choose(false)),
        tab('观看历史', recent, () => choose(true)),
        btn(
          '离线文件',
          () => openDownloads(context),
          icon: Icons.download_done_rounded,
        ),
        SizedBox(
          width: 210,
          child: TextField(
            controller: query,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: '筛选片名',
              prefixIcon: const Icon(Icons.search, size: 19),
              suffixIcon: q.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空',
                      onPressed: () => choose(recent),
                      icon: const Icon(Icons.close, size: 16),
                    ),
            ),
            onChanged: (v) {
              reset();
              setState(() => q = v.trim().toLowerCase());
            },
          ),
        ),
        if (recent && items.isNotEmpty)
          btn('清空历史', () async {
            if (await confirm(context, '确认清空全部 ${items.length} 条观看历史？') &&
                mounted) {
              box.data[key] = [];
              if (!saveChanges()) box.data[key] = items;
              invalidate();
            }
          }, icon: Icons.delete_outline),
      ]),
      gap,
      if (videos.isEmpty)
        empty(
          q.isNotEmpty
              ? '没有匹配的影片'
              : recent
              ? '暂无观看记录，播放过的影片会出现在这里'
              : '暂无收藏，在影片详情页点击星标即可添加',
        )
      else
        grid(videos, remove: (v) => remove(key, v)),
    ], controller: controller);
  }
}

Future<bool> confirm(BuildContext context, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(message),
        actions: [
          btn('取消', () => Navigator.pop(c)),
          btn('确认', () => Navigator.pop(c, true), primary: true),
        ],
      ),
    ) ??
    false;
