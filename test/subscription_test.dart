import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

class _Store extends Box {
  int writes = 0;
  @override
  void save() {
    writes++;
    super.save();
  }
}

void main() {
  late Directory scratch;
  late _Store box;
  late HttpServer server;
  late String origin;
  late Completer<void> started, unblock, fast;
  late List<String> calls;
  setUp(() async {
    scratch = Directory.systemTemp.createTempSync('source_sync');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    box = _Store()..file = File('${scratch.path}/test.json');
    started = Completer();
    unblock = Completer();
    fast = Completer();
    calls = [];
    server.listen((req) async {
      final path = req.uri.path, res = req.response;
      calls.add(path);
      if (path == '/moved') {
        await res.redirect(Uri.parse('$origin/folder/store'));
        return;
      }
      if (path == '/folder/store') {
        res.write(
          jsonEncode({
            'urls': ['./child'],
          }),
        );
      } else if (path == '/broken') {
        res.statusCode = 404;
      } else {
        if (path == '/slow') {
          started.complete();
          await unblock.future;
        }
        res.write(
          jsonEncode({
            'name': 'new $path',
            'sites': [
              {'key': 'api', 'api': './api', 'name': path},
            ],
            if (path == '/large') 'padding': '好' * 70000,
          }),
        );
      }
      try {
        await res.close();
      } on IOException {
        // Request cancellation can close the connection first.
      }
      if (path == '/fast') fast.complete();
    });
  });
  tearDown(() async {
    if (!unblock.isCompleted) unblock.complete();
    await server.close(force: true);
    scratch.deleteSync(recursive: true);
  });

  J source(String path) => {
    'name': 'old $path',
    'path': '$origin$path',
    'alias': '别名 $path',
    'enabled': path != '/disabled',
    'sites': [
      {'name': 'old $path', 'key': 'k', 'api': '$origin/api'},
    ],
  };
  void preset(List<String> paths) {
    box.data = {'sources': paths.map(source).toList()};
    box.save();
    box.writes = 0;
  }

  test('保留根站点与首页，子订阅乱序响应仍按输入顺序合并，重定向后使用新基址', () async {
    final load = box.subscription(
      jsonEncode({
        'sites': [
          {'key': 'top', 'name': '主站', 'api': '/api'},
          {'key': 'top', 'name': '重复', 'api': '/api2'},
          {},
        ],
        'warnings': ['不能信任配置内的提示'],
        'tvboxDesktop': {
          'home': {
            'sections': [
              {'site': 'top', 'title': '首页'},
            ],
          },
        },
        'urls': ['/slow', '/fast', '/moved', '/large', '/broken'],
      }),
      '$origin/root',
    );
    await Future.wait([
      started.future,
      fast.future,
    ]).timeout(const Duration(seconds: 5));
    expect(calls, isNot(contains('/broken')));
    unblock.complete();
    final data = await load;
    final sites = maps(data['sites']);
    expect(sites.map((s) => s['name']), [
      '主站',
      '/slow',
      '/fast',
      '/folder/child',
      '/large',
    ]);
    expect(sites[3]['api'], '$origin/folder/api');
    expect(data['tvboxDesktop']['home']['sections'][0]['site'], 'top');
    expect(data['warnings'], [
      '跳过 1 个格式错误或缺少接口的站点',
      '跳过 1 个标识重复的站点',
      '第 5 个子订阅未能读取',
    ]);
  });

  for (final all in [false, true]) {
    test('${all ? "全部" : "单项"}同步中断，不替换任何原配置或写临时文件', () async {
      preset(['/slow', '/fast']);
      final before = box.file.readAsStringSync();
      final scope = RequestScope();
      final action = all
          ? box.syncAll(scope)
          : box.sync('$origin/slow', scope: scope);
      final done = expectLater(action, throwsA(isA<RequestCancelled>()));
      await started.future;
      if (all) await fast.future;
      scope.cancel();
      await done.timeout(const Duration(seconds: 3));
      expect(box.writes, 0);
      expect(box.file.readAsStringSync(), before);
      expect(jsonEncode(box.data), before);
      expect(scratch.listSync(), hasLength(1));
    });
  }

  test('批量同步保留失败或停用的配置，并跳过请求期间手动变更的配置', () async {
    preset(['/slow', '/broken', '/fast', '/disabled']);
    final action = box.syncAll(RequestScope());
    await started.future;
    final changed = box.sources;
    changed[0] = {...changed[0], 'alias': '手动更改'};
    box.data['sources'] = changed;
    unblock.complete();
    final failures = await action;
    expect(failures.single, contains('别名 /broken'));
    expect(calls, unorderedEquals(['/slow', '/broken', '/fast']));
    expect(box.writes, 1);
    expect(box.sources[0]['alias'], '手动更改');
    expect(box.sources.map((s) => s['name']), [
      'old /slow',
      'old /broken',
      'new /fast',
      'old /disabled',
    ]);
    expect(box.sources[2]['alias'], '别名 /fast');
    expect(jsonDecode(box.file.readAsStringSync()), box.data);
  });

  test('单条超时保留旧配置，其他站点只落盘一次', () async {
    preset(['/slow', '/fast']);
    box.data['timeout'] = 1;
    final errors = await box.syncAll(RequestScope());
    expect(errors.single, contains('超时'));
    expect(box.writes, 1);
    expect(box.sources.first['name'], 'old /slow');
    expect(box.sources.last['name'], 'new /fast');
  });

  test('写入失败回滚内存中的所有订阅', () async {
    preset(['/fast']);
    final previous = box.data['sources'];
    box.file = File('${scratch.path}/missing/test.json');
    await expectLater(
      box.syncAll(RequestScope()),
      throwsA(isA<FileSystemException>()),
    );
    expect(box.data['sources'], same(previous));
  });

  test('单订阅剔除伪造提示及非法配置，保留真正的跳过原因', () {
    final obj = parseConfig(
      '{"sites":[{},{"api":"/api"},{"api":"/api"}],"warnings":["伪造"]}',
      '$origin/ok',
    );
    expect(obj['warnings'], ['跳过 1 个格式错误或缺少接口的站点', '跳过 1 个标识重复的站点']);
    expect(
      () => parseConfig('{"sites":[{}]}', '$origin/bad'),
      throwsFormatException,
    );
  });
}
