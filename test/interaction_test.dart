import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/main.dart';
import 'package:reeltide/core.dart';

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType? get contentType => ContentType.json;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  final J body;
  _Response(this.body);
  @override
  HttpHeaders get headers => _Headers();
  @override
  int get statusCode => 200;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(jsonEncode(body))).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _requests = <Uri>[];

class _Request extends Fake implements HttpClientRequest {
  final Uri url;
  _Request(this.url);
  @override
  bool followRedirects = true;
  @override
  HttpHeaders get headers => _Headers();
  @override
  Future<HttpClientResponse> close() async {
    _requests.add(url);
    if (url.host == 'board.invalid') {
      return _Response({
        'subjects': [
          {
            'title': '测试剧',
            'year': 2025,
            'rating': {'value': 8.5},
          },
        ],
      });
    }
    final q = url.queryParameters;
    final items = [
      for (int i = 0; i < 201; i++) '第${i + 1}集\$https://test.invalid/$i.mp4',
    ].join('#');
    final title = q['wd'] ?? '测试剧';
    return _Response({
      'class': [
        {'type_id': 1, 'type_name': '电影片', 'type_pid': 0},
        {'type_id': 6, 'type_name': '动作片', 'type_pid': 1},
      ],
      'pagecount': q['wd'] == '短页' && url.host == 'b.invalid' ? 1 : 2,
      'list': [
        {
          'vod_id': 'a',
          'vod_name': title,
          'vod_content': '测试简介' * 90,
          'vod_year': '2025',
          'vod_remarks': q['t'] == '6'
              ? '动作分类'
              : q['pg'] == '2'
              ? '第二页'
              : '更新',
          'vod_play_from': r'web$$$m3u8',
          'vod_play_url': items + r'$$$' + items,
        },
        if (q['wd'] != null) {'vod_id': 'b', 'vod_name': '$title 预告片'},
      ],
    });
  }
}

class _Client extends Fake implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(url);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(url);
  @override
  void close({bool force = false}) {}
}

class _Network extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    _requests.clear();
    dir = Directory.systemTemp.createTempSync();
    box.file = File('${dir.path}/test.json');
    box.invalidate();
    box.data = {
      'sources': [
        {
          'name': '测试订阅',
          'path': 'test.source',
          'sites': [
            for (final n in ['甲站', '乙站'])
              {
                'key': n,
                'name': n,
                'api': 'https://${n == "甲站" ? "a" : "b"}.invalid/api',
              },
          ],
          'lives': [
            {
              'name': '内嵌列表',
              'channels': [
                for (int i = 0; i < 150; i++)
                  {
                    'name': '频道 $i',
                    'urls': ['http://test.invalid/$i'],
                  },
              ],
            },
          ],
        },
      ],
    };
  });
  tearDown(() {
    dir.deleteSync(recursive: true);
  });
  Future<void> app(
    WidgetTester t, {
    double width = 1280,
    double height = 720,
  }) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    await t.pumpWidget(const App());
    await t.pumpAndSettle();
  }

  Future<void> click(WidgetTester t, String s) async {
    final f = find.text(s).first;
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets(
    'Ctrl+K 切页搜索、回车、去重与保留搜索结果',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '分类浏览');
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      final input = find.byType(EditableText).first;
      expect(t.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      await t.enterText(input, '星海');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('星海 预告片'), findsNothing);
      expect(find.text('2 个源'), findsOneWidget);
      await click(t, '隐藏解说与预告  2');
      expect(find.text('星海 预告片'), findsOneWidget);
      await click(t, '首页');
      await click(t, '聚合搜索');
      expect(find.text('星海 预告片'), findsOneWidget);
      await t.tap(find.byTooltip('清空搜索'));
      await t.pumpAndSettle();
      expect(find.text('本次搜索'), findsOneWidget);
    }, _Network()),
  );
  testWidgets(
    '按站筛选保留第二页，跳过无更多页的来源，不重复搜索',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await t.enterText(find.byType(EditableText).first, '短页');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      int calls() =>
          _requests.where((u) => u.queryParameters['wd'] == '短页').length;
      expect(calls(), 2);
      await click(t, '下一页');
      expect(calls(), 3);
      expect(find.text('第二页'), findsOneWidget);
      await click(t, '乙站  0');
      expect(find.text('返回第一页'), findsOneWidget);
      await click(t, '甲站  2');
      expect(find.text('第二页'), findsOneWidget);
      await click(t, '全部站点');
      expect(find.text('第二页'), findsOneWidget);
      expect(calls(), 3);
      expect(t.takeException(), isNull);
    }, _Network()),
  );

  testWidgets(
    '停用限定搜索的站点，不把旧关键词转发到其他站点',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await t.tap(find.byTooltip('搜索范围 · 全部 · 甲站'));
      await t.pumpAndSettle();
      await click(t, '本站 · 甲站');
      await t.enterText(find.byType(EditableText).first, '私人片单');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      await click(t, '影视源');
      await t.tap(find.byType(Switch).first);
      await t.pumpAndSettle();
      await click(t, '聚合搜索');
      expect(find.text('本次搜索'), findsOneWidget);
      expect(
        _requests
            .where((u) => u.queryParameters['wd'] == '私人片单')
            .map((u) => u.host),
        ['a.invalid'],
      );
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '深浅外观保存并在窄窗中用首字母选择本地建议',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      box.data['history'] = [
        {
          'site': {'uid': 'x', 'name': '本机'},
          'vod_id': '1',
          'vod_name': '潮汐来信',
        },
      ];
      await app(t, width: 760, height: 520);
      await t.tap(find.byTooltip('外观'));
      await t.pumpAndSettle();
      await click(t, '深色');
      expect(box.data['appearance'], 'dark');
      expect(
        Theme.of(t.element(find.byType(Shell))).brightness,
        Brightness.dark,
      );
      final input = find.byType(EditableText).first;
      await t.enterText(input, 'cxlx');
      await t.pump(const Duration(milliseconds: 180));
      await t.pumpAndSettle();
      expect(find.text('本地片名建议'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(t.widget<EditableText>(input).controller.text, '潮汐来信');
      expect(find.text('2 个源'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '多站点侧栏可收起，切换站点后可以只请求本站',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      final list = box.data['sources'][0]['sites'] as List;
      for (int i = 0; i < 8; i++) {
        list.add({
          'key': 'n$i',
          'name': '本地站点 $i',
          'api': 'https://example.invalid/$i',
        });
      }
      await app(t);
      await click(t, '分类浏览');
      await click(t, '本地站点 0');
      await t.tap(find.byTooltip('收起站点栏'));
      await t.pumpAndSettle();
      expect(find.byTooltip('展开站点栏'), findsOneWidget);
      await t.tap(find.byTooltip('搜索范围 · 全部 · 本地站点 0'));
      await t.pumpAndSettle();
      await click(t, '本站 · 本地站点 0');
      await t.enterText(find.byType(EditableText).first, '远山');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.textContaining('1 / 1 个站点已完成'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '多源分类与翻页',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '分类浏览');
      await click(t, '电影');
      expect(find.text('动作分类'), findsOneWidget);
      await click(t, '最近更新');
      await click(t, '下一页');
      expect(find.text('第二页'), findsOneWidget);
    }, _Network()),
  );
  testWidgets(
    '长剧详情、分页选集、倒序和收藏',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '测试剧');
      expect(find.text('第60集'), findsOneWidget);
      expect(find.text('第61集'), findsNothing);
      await click(t, '61 – 120');
      expect(find.text('第61集'), findsOneWidget);
      await click(t, '倒序');
      expect(find.text('第201集'), findsOneWidget);
      await click(t, '收藏');
      expect(maps(box.data['favorites']), hasLength(1));
      await click(t, '返回');
      await click(t, '收藏与历史');
      expect(find.text('测试剧'), findsOneWidget);
    }, _Network()),
  );
  testWidgets(
    '粘贴直播列表并通过本地节目单显示当前与下一节目',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final guide = File('${dir.path}/guide.json')
        ..writeAsStringSync(
          jsonEncode({
            '海岸频道': [
              {'title': '沿岸日出', 'start': now - 60000, 'end': now + 900000},
              {'title': '小镇故事', 'start': now + 900000, 'end': now + 990000},
            ],
          }),
        );
      await app(t, width: 760, height: 520);
      await t.tap(find.byIcon(Icons.live_tv_outlined).first);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('管理直播列表'));
      await t.pumpAndSettle();
      await click(t, '粘贴文本');
      await t.enterText(
        find.widgetWithText(TextField, 'M3U / 分组 TXT 内容'),
        '自定义,#genre#\n海岸频道,https://example.test/feed.m3u8',
      );
      await t.enterText(
        find.widgetWithText(TextField, '节目单网址或文件（选填，支持 XMLTV / JSON）'),
        guide.path,
      );
      await click(t, '添加列表');
      await click(t, '完成');
      await click(t, '自定义');
      for (var i = 0; i < 50 && find.text('沿岸日出').evaluate().isEmpty; i++) {
        // A real file stream needs multiple OS turns and fake-clock flushes.
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pumpAndSettle();
      }
      expect(find.text('海岸频道'), findsOneWidget);
      expect(find.text('沿岸日出'), findsOneWidget);
      expect(find.textContaining('小镇故事'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '直播内嵌列表、收藏与筛选',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '电视直播');
      expect(find.text('频道 0'), findsOneWidget);
      await t.tap(find.byTooltip('收藏频道').first);
      await t.pumpAndSettle();
      await click(t, '我的频道');
      expect(find.text('频道 0'), findsOneWidget);
      expect(find.text('频道 1'), findsNothing);
      await click(t, '内嵌列表');
      await t.enterText(find.byType(TextField).last, '频道 145');
      await t.pumpAndSettle();
      expect(find.text('频道 145'), findsWidgets);
      expect(find.text('频道 0'), findsNothing);
    }, _Network()),
  );
  testWidgets(
    '最小窗口长站名、长账号和筛选器无溢出',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      box.data['sources'][0]['sites'][0]['name'] = '影视站' * 55;
      await app(t, width: 742, height: 480);
      expect(t.takeException(), isNull);
      for (final icon in [
        Icons.grid_view_rounded,
        Icons.live_tv_outlined,
        Icons.layers_outlined,
        Icons.tune_rounded,
      ]) {
        await t.tap(find.byIcon(icon).first);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
    }, _Network()),
  );

  testWidgets(
    '收藏撤销和首页更新',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      final item = {
        'vod_id': '1',
        'vod_name': '单条收藏',
        'site': {'uid': 'A', 'name': '示例'},
      };
      box.data['favorites'] = [item];
      box.data['history'] = [
        {...item, 'episode': '第 2 集', 'position': 200, 'ratio': 0.2},
      ];
      await app(t);
      await click(t, '收藏与历史');
      await t.tap(find.byTooltip('移除'));
      await t.pumpAndSettle();
      expect(maps(box.data['favorites']), isEmpty);
      await click(t, '撤销');
      expect(maps(box.data['favorites']), hasLength(1));
      await click(t, '观看历史');
      await click(t, '清空历史');
      await click(t, '确认');
      expect(maps(box.data['history']), isEmpty);
      await click(t, '首页');
      expect(find.text('继续观看'), findsNothing);
    }, _Network()),
  );
  testWidgets(
    '添加手动站点，可限制搜索且不影响订阅同步',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '影视源');
      await click(t, '添加站点');
      await t.enterText(find.widgetWithText(TextField, '站点名称'), '档案室');
      await t.enterText(
        find.widgetWithText(TextField, '服务根地址'),
        'https://example.invalid/files',
      );
      await click(t, '允许搜索');
      await click(t, '保存站点');
      expect(box.sites, hasLength(3));
      expect(box.sites.first['name'], '档案室');
      expect(classify(box.sites.first), SiteKind.alist);
      expect(searchSites(box.enabled, SearchRange.all, ''), hasLength(2));
      expect(box.sections, hasLength(2));
      await t.tap(find.byTooltip('管理站点'));
      await t.pumpAndSettle();
      await click(t, '移除站点');
      await click(t, '确认');
      expect(box.sites, hasLength(2));
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '更换媒体库来源清空旧密码和令牌，同源改路径不清空',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      box.data['mySites'] = [
        {
          'name': '资料站',
          'key': 'fixture',
          'adapter': 'alist',
          'api': 'https://a.invalid',
          'token': 'secret',
          'password': 'test',
          'home': false,
        },
      ];
      await app(t);
      await click(t, '影视源');
      await t.tap(find.byTooltip('管理站点'));
      await t.pumpAndSettle();
      await click(t, '编辑站点');
      final field = find.widgetWithText(TextField, '服务根地址');
      String value(String label) => t
          .widget<TextField>(find.widgetWithText(TextField, label))
          .controller!
          .text;
      await t.enterText(field, 'https://a.invalid/library');
      expect(value('访问令牌（可选）'), 'secret');
      await t.enterText(field, 'https://a.invalid:8888/library');
      expect(value('访问令牌（可选）'), isEmpty);
      expect(value('目录密码（可选）'), isEmpty);
      await click(t, '保存站点');
      expect(box.sites.first['token'], isEmpty);
      expect(box.sites.first['password'], isEmpty);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '变更配对地址和 AI 接口来源不会继续使用旧凭据',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      box.data.addAll({
        'endpoint': 'https://old.invalid/ai',
        'model': 'local',
        'token': 'secret',
      });
      await app(t);
      await click(t, '设置');
      await click(t, '配对服务');
      final code = find.widgetWithText(TextField, '一次性配对码');
      await t.enterText(code, 'old');
      await t.enterText(
        find.widgetWithText(TextField, '服务地址'),
        'http://127.0.0.1:9999/',
      );
      expect(t.widget<TextField>(code).controller!.text, isEmpty);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await click(t, 'AI 看点');
      await t.enterText(
        find.widgetWithText(TextField, '接口完整地址'),
        'https://new.invalid/ai',
      );
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'API Key'))
            .controller!
            .text,
        isEmpty,
      );
      await click(t, '保存设置');
      expect(box.data['token'], isEmpty);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '启用与停用影视源后首页栏目立即刷新',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '影视源');
      expect(box.enabled, hasLength(2));
      await t.tap(find.byType(Switch).first);
      await t.pumpAndSettle();
      expect(box.enabled, hasLength(1));
      await click(t, '首页');
      expect(find.text('甲站 · 最近更新'), findsNothing);
      expect(find.text('乙站 · 最近更新'), findsOneWidget);
    }, _Network()),
  );
  testWidgets(
    '窄窗检查单站、查看响应摘要、重试和批量筛选',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t, width: 742, height: 480);
      await t.tap(find.byIcon(Icons.tune_rounded).first);
      await t.pumpAndSettle();
      await click(t, '站点体检');
      await click(t, '体检本站');
      await click(t, '请求与响应 · 1');
      expect(find.textContaining('HTTP 200'), findsAtLeastNWidgets(1));
      await t.ensureVisible(find.byTooltip('重试搜索'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('重试搜索'));
      await t.pumpAndSettle();
      await click(t, '体检全部');
      expect(find.text('仅异常 · 2'), findsOneWidget);
      await click(t, '仅异常 · 2');
      expect(find.text('复测异常'), findsOneWidget);
      t.view.physicalSize = const Size(1280, 720);
      await t.pumpAndSettle();
      await click(t, '乙站');
      expect(find.textContaining('乙站   ·'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '窄窗片库排序、选择远程榜单并查找匹配来源',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      box.data['boardSource'] = 'https://board.invalid/list';
      await app(t, width: 742, height: 480);
      await click(t, '片库与榜单');
      await click(t, '口碑榜');
      expect(find.textContaining('当前筛选没有作品'), findsOneWidget);
      await click(t, '我的榜单');
      await t.tap(find.byType(PosterCard).first);
      await t.pumpAndSettle();
      expect(find.text('查找播放源'), findsOneWidget);
      expect(find.text('查看线路'), findsNothing);
      await click(t, '查找播放源');
      await click(t, '查看线路');
      expect(find.text('立即播放'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '最小窗口可以进入配对管理与离线任务列表',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t, width: 742, height: 480);
      await t.tap(find.byIcon(Icons.tune_rounded).first);
      await t.pumpAndSettle();
      await click(t, '配对服务');
      expect(find.text('一次性配对码'), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.star_border_rounded).first);
      await t.pumpAndSettle();
      await click(t, '离线文件');
      expect(find.text('打开本地视频'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, _Network()),
  );
  testWidgets(
    '窄窗显示订阅接入状态，隐藏配置路径与接口凭证',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      final entry = box.sources.single;
      entry['path'] = 'https://src.invalid/secret?token=example';
      entry['warnings'] = ['跳过 1 个标识重复的站点'];
      entry['sites'] = [
        ...maps(entry['sites']),
        {'key': 'x', 'name': '扩展', 'api': 'csp_Sample', 'type': 3},
        {'key': 'y', 'name': '未知', 'api': 'unknown'},
        {
          'key': 'z',
          'name': 'https://abc.invalid/?token=example',
          'api': 'csp_Secret',
        },
      ];
      await app(t, width: 760, height: 520);
      await t.tap(find.byTooltip('设置').first);
      await t.pumpAndSettle();
      final info = find.byTooltip('查看接入情况');
      await t.ensureVisible(info);
      await t.pumpAndSettle();
      expect(find.text('https://src.invalid'), findsOneWidget);
      expect(find.textContaining('token=example'), findsNothing);
      await t.tap(info);
      await t.pumpAndSettle();
      expect(find.text('订阅接入情况'), findsOneWidget);
      expect(find.textContaining('已识别 2 / 5'), findsOneWidget);
      expect(find.textContaining('待配对'), findsWidgets);
      expect(find.textContaining('暂不支持'), findsOneWidget);
      expect(find.text('跳过 1 个标识重复的站点'), findsOneWidget);
      expect(find.textContaining('token=example'), findsNothing);
      await click(t, '关闭');
      expect(t.takeException(), isNull);
    }, _Network()),
  );

  testWidgets(
    '设置校验失败不落盘，修正后立即生效',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t);
      await click(t, '设置');
      await click(t, '通用与播放');
      final n = find.widgetWithText(TextField, '并发请求数');
      await t.enterText(n, '80');
      await t.pumpAndSettle();
      await click(t, '保存设置');
      expect(box.parallel, 6);
      await t.enterText(n, '12');
      await t.pumpAndSettle();
      await click(t, '保存设置');
      expect(box.parallel, 12);
      expect(jsonDecode(box.file.readAsStringSync())['parallel'], 12);
      await click(t, 'AI 看点');
      await click(t, '数据与缓存');
      await click(t, '清理缓存');
      expect(box.cachedCount, 0);
    }, _Network()),
  );
  testWidgets(
    '窄窗口的长片名、选集、返回和收起侧栏',
    (t) => HttpOverrides.runWithHttpOverrides(() async {
      await app(t, width: 742, height: 480);
      await click(t, '测试剧');
      await click(t, '展开简介');
      await click(t, '返回');
      expect(t.takeException(), isNull);
      await t.tap(find.byIcon(Icons.search).first);
      await t.pumpAndSettle();
      expect(find.text('按 Ctrl + K 快速定位搜索框'), findsOneWidget);
    }, _Network()),
  );
}
