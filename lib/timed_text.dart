part of 'main.dart';

class _TimedText {
  final _PlayerViewState view;
  _Watch get s => view.s;
  Player get player => view.player;
  BuildContext get context => view.routeContext;
  _TimedText(this.view) {
    identity = episodeKey(s.ep.name);
  }
  final sources = <String, List<Bullet>>{};
  List<Bullet> shown = [];
  String? chosen;
  bool enabled = false, busy = false;
  J params = box.data['bullets'] is J
      ? {...box.data['bullets']}
      : <String, dynamic>{};
  late BulletPreferences prefs = BulletPreferences.read(params);
  late String identity;
  RequestScope? job;
  int subDelay = 0, loaded = -1;
  SubtitleTrack? external;
  void dispose() {
    job?.cancel();
  }

  void changed() {
    job?.cancel();
    job = null;
    busy = false;
    final next = episodeKey(s.ep.name);
    if (next != identity || s.live) {
      external = null;
      chosen = null;
      subDelay = 0;
      sources.clear();
      shown = [];
      identity = next;
    }
  }

  Future<void> apply(int id) async {
    if (loaded == id || !s.valid(id)) return;
    loaded = id;
    try {
      if (external != null) await player.setSubtitleTrack(external!);
      if (!s.valid(id)) return;
      final native = player.platform;
      if (native is NativePlayer) {
        await native.setProperty(
          'sub-delay',
          (subDelay / 1000).toStringAsFixed(1),
        );
      }
    } catch (_) {
      if (s.valid(id)) view.hint('字幕暂时无法载入');
    }
  }

  Future<void> delay(int value) async {
    final n = player.platform;
    if (n is! NativePlayer) return;
    final id = s.generation;
    try {
      value = value.clamp(-60000, 60000);
      await n.setProperty('sub-delay', (value / 1000).toStringAsFixed(1));
      if (s.valid(id)) view.redraw(() => subDelay = value);
    } catch (_) {
      if (s.valid(id)) view.hint('字幕时间调整失败');
    }
  }

  void toggle() {
    if (sources.isEmpty) {
      view.panelAt(3);
      view.hint('请选择弹幕文件或在线匹配');
      return;
    }
    view.redraw(() => enabled = !enabled);
    view.hint(enabled ? '已显示弹幕' : '已隐藏弹幕');
  }

  void change(String key, dynamic value, {bool save = true}) {
    view.redraw(() {
      params[key] = value;
      prefs = BulletPreferences.read(params);
      box.data['bullets'] = params;
    });
    if (save) saveChanges();
  }

  void select(String? name) {
    view.redraw(() {
      chosen = name;
      shown = name != null
          ? sources[name] ?? []
          : (sources.values.expand((items) => items).toList()
              ..sort((a, b) => a.time.compareTo(b.time)));
      enabled = shown.isNotEmpty;
    });
  }

  Future<String?> textInput({
    required String title,
    required String hint,
    required String initial,
    required String action,
    String? help,
  }) async {
    var text = initial;
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 540,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (help != null) ...[label(help, color: grey), gap],
              TextFormField(
                autofocus: true,
                initialValue: initial,
                onChanged: (s) => text = s,
                decoration: InputDecoration(hintText: hint),
                onFieldSubmitted: (v) => Navigator.pop(c, v.trim()),
              ),
            ],
          ),
        ),
        actions: [
          btn('取消', () => Navigator.pop(c)),
          btn(action, () => Navigator.pop(c, text.trim()), primary: true),
        ],
      ),
    );

    return result;
  }

  Future<void> load({required bool bullets, required bool online}) async {
    if (busy) return;
    final id = s.generation;
    final scope = job = RequestScope();
    bool active() => !scope.cancelled && view.mounted && s.valid(id);
    view.redraw(() => busy = true);
    try {
      String? raw;
      String filename, uri;
      if (online) {
        final key = bullets ? 'commentApi' : 'subtitleApi';
        final template = await textInput(
          title: bullets ? '在线匹配弹幕' : '在线搜索字幕',
          hint: '文件链接或搜索接口模板',
          initial: str(box.data[key]),
          action: '请求',
          help:
              '填写可信的 HTTP(S) 地址。可使用 {title}、{episode}、{number}、{year}、{season}，点击请求后会发送对应资料。支持直链或 JSON 列表。',
        );
        if (!active() || template == null || template.isEmpty) return;
        uri = matchEndpoint(template, s.widget.video, s.ep.name);
        filename = Uri.parse(uri).host;
        var base = uri;
        raw = await box.get(
          uri,
          scope: scope,
          resolved: (address) => base = address,
        );
        if (!active()) return;
        final choices = await matchChoices(raw, base);
        if (!active()) return;
        if (choices.isNotEmpty) {
          final route = context;
          if (!route.mounted) return;
          final result = await showDialog<FileChoice>(
            context: route,
            builder: (c) => SimpleDialog(
              title: Text(bullets ? '选择弹幕' : '选择字幕'),
              children: [
                for (final item in choices)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(c, item),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(item.label, max: 2),
                        label(Uri.parse(item.url).host, color: grey, size: 12),
                      ],
                    ),
                  ),
              ],
            ),
          );
          if (!active() || result == null) return;
          uri = result.url;
          filename = result.label;
          raw = await box.get(uri, scope: scope);
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: bullets
              ? ['xml', 'json', 'ass', 'ssa']
              : ['srt', 'ass', 'ssa', 'vtt', 'scc', 'ttml', 'sub'],
        );
        final file = result?.files.single;
        if (!active() || file == null || file.path == null) return;
        if (file.size > 12000000) throw const FormatException('文件不得超过 12 MB');
        filename = file.name;
        final f = File(file.path!);
        uri = f.uri.toString();
        if (bullets) raw = await f.readAsString();
      }
      if (!active()) return;
      if (bullets) {
        await add(filename, raw!, active);
      } else {
        if (raw != null &&
            (raw.trim().isEmpty ||
                raw.length > 12000000 ||
                RegExp(
                  r'^\s*(?:\{|<html|<!DOCTYPE html)',
                  caseSensitive: false,
                ).hasMatch(raw))) {
          throw const FormatException('没有找到字幕内容');
        }
        final track = raw == null
            ? SubtitleTrack.uri(uri, title: filename)
            : SubtitleTrack.data(raw, title: filename);
        await setTrack(track, remember: true);
      }
    } catch (e) {
      if (active()) {
        view.hint('加载失败 · ${e is FormatException ? e.message : friendly(e)}');
      }
    } finally {
      if (active()) view.redraw(() => busy = false);
      scope.cancel();
    }
  }

  Future<void> setTrack(SubtitleTrack track, {bool remember = false}) async {
    final id = s.generation;
    try {
      await player.setSubtitleTrack(track);
      if (!s.valid(id)) return;
      view.redraw(() => external = remember ? track : null);
      view.hint(track.id == 'no' ? '字幕已关闭' : '已选择字幕轨道');
    } catch (_) {
      if (s.valid(id)) view.hint('无法选择字幕轨道');
    }
  }

  Future<void> add(String filename, String raw, bool Function() active) async {
    final items = raw.length > 90000
        ? await compute(parseBullets, raw)
        : parseBullets(raw);
    if (!active()) return;
    if (sources.length >= 8 && !sources.containsKey(filename)) {
      sources.remove(sources.keys.first);
    }
    sources[filename] = items;
    select(filename);
    view.hint('已载入 ${items.length} 条弹幕');
  }

  Widget timing(int ms, ValueChanged<int> update, {int step = 100}) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      view.icon(
        Icons.remove,
        '提前 $step ms',
        () => update(ms - step),
        light: false,
        size: 18,
      ),
      TextButton(
        onPressed: () => update(0),
        child: Text('${(ms / 1000).toStringAsFixed(1)} 秒'),
      ),
      view.icon(
        Icons.add,
        '推后 $step ms',
        () => update(ms + step),
        light: false,
        size: 18,
      ),
    ],
  );
  Widget controls(bool bullets) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: btn(
              '本地导入',
              busy ? null : () => load(bullets: bullets, online: false),
              icon: Icons.folder_open_outlined,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: btn(
              '在线匹配',
              busy ? null : () => load(bullets: bullets, online: true),
              icon: Icons.search_rounded,
            ),
          ),
        ],
      ),
      if (busy) const LinearProgressIndicator(minHeight: 2),
    ],
  );
  Widget subtitles() => ExpansionTile(
    dense: true,
    title: label('字幕与同步', bold: true),
    children: [
      controls(false),
      const SizedBox(height: 9),
      label('延时微调 · 点击时间归零', color: grey, size: 12),
      timing(subDelay, delay),
      if (external != null)
        ListTile(
          dense: true,
          selected: true,
          title: label(external!.title, max: 1),
        ),
      for (final t in player.state.tracks.subtitle)
        if (external == null ||
            t.title != external!.title ||
            t.id == 'no' ||
            t.id == 'auto')
          ListTile(
            selected: external == null && t == player.state.track.subtitle,
            dense: true,
            title: label(
              t.id == 'auto'
                  ? '自动选择'
                  : t.id == 'no'
                  ? '关闭字幕'
                  : t.title ?? t.language ?? '字幕 ${t.id}',
              max: 2,
            ),
            onTap: () => setTrack(t),
          ),
    ],
  );
  Widget adjust(
    String name,
    String key,
    double value,
    double low,
    double high,
    int divisions,
    String display,
  ) => Column(
    children: [
      Row(
        children: [
          Expanded(child: label(name)),
          label(display, color: blue, bold: true),
        ],
      ),
      Slider(
        min: low,
        max: high,
        value: value,
        divisions: divisions,
        onChanged: (v) => change(key, v, save: false),
        onChangeEnd: (_) => saveChanges(),
      ),
    ],
  );
  Widget bullets() => ListView(
    padding: const EdgeInsets.fromLTRB(14, 5, 14, 24),
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: label('显示弹幕  D', bold: true),
        subtitle: label(
          '${shown.length} 条 · ${sources.length} 个来源',
          color: grey,
          size: 12,
        ),
        value: enabled,
        onChanged: sources.isEmpty ? null : (_) => toggle(),
      ),
      controls(true),
      gap,
      if (sources.isNotEmpty) ...[
        DropdownButton<String>(
          isExpanded: true,
          value: chosen ?? '',
          items: [
            const DropdownMenuItem(value: '', child: Text('全部来源')),
            for (final e in sources.entries)
              DropdownMenuItem(
                value: e.key,
                child: label('${e.key} · ${e.value.length}', max: 1),
              ),
          ],
          onChanged: (key) => select(key == '' ? null : key),
        ),
      ],
      adjust('字号', 'size', prefs.size, 14, 48, 34, '${prefs.size.round()}'),
      adjust(
        '不透明度',
        'opacity',
        prefs.opacity,
        .15,
        1,
        17,
        '${(prefs.opacity * 100).round()}%',
      ),
      adjust(
        '显示区域',
        'region',
        prefs.region,
        .25,
        1,
        3,
        '${(prefs.region * 100).round()}%',
      ),
      adjust(
        '滚动时长',
        'seconds',
        prefs.seconds,
        4,
        16,
        12,
        '${prefs.seconds.round()} 秒',
      ),
      flow([
        for (final style in ['原色', '纯白', '彩色'])
          tab(style, prefs.palette == style, () => change('palette', style)),
      ]),
      gap,
      label('弹幕时间偏移', color: grey, size: 12),
      timing(
        prefs.delay,
        (ms) => change('delay', ms.clamp(-120000, 120000)),
        step: 500,
      ),
      view.setting(
        '屏蔽词',
        Icons.filter_alt_outlined,
        () async {
          final text = await textInput(
            title: '编辑屏蔽词',
            hint: '用中文或英文逗号分隔',
            initial: str(params['words']),
            action: '保存',
          );
          if (text != null && view.mounted) change('words', text);
        },
        info: prefs.words.isEmpty ? '未设置' : prefs.words.join('、'),
      ),
      label('可导入 XML、JSON、ASS 或 SSA 文件。只在匹配时向指定接口请求数据。', size: 12, color: grey),
    ],
  );
}
