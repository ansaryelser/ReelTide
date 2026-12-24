import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  final data = jsonEncode({
    'channels': [
      {
        'name': '口碑',
        'subjects': [
          {
            'title': '星海',
            'id': '1234',
            'year': '2024',
            'type': 'tv',
            'season': 2,
            'rating': {'value': 8.6},
            'episode_count': 18,
            'images': {'large': '/pic.jpg'},
            'casts': [
              {'name': '张三'},
            ],
            'vod_play_url': 'https://private.invalid',
            'site': {'api': 'https://private.invalid'},
            'headers': {'Authorization': 'private'},
          },
          {
            'subject': {
              'title': '风',
              'rating': {'average': 9},
              'type': 'movie',
              'id': 13,
              'year': 2023,
            },
          },
        ],
      },
      {
        'name': '短片',
        'list': [
          {'vod_name': '星海', 'vod_year': 2018, 'vod_score': 7},
          {'vod_name': '星海', 'vod_year': 2018},
        ],
      },
    ],
  });
  test('多个榜单、嵌套条目与结构化元信息，只保留展示字段', () {
    final lists = readBoards(
      data,
      base: 'https://example.invalid/dir/list.json',
    );
    expect(lists.keys, ['口碑', '短片']);
    final work = lists['口碑']!.first;
    expect(work['vod_pic'], 'https://example.invalid/pic.jpg');
    expect(work['vod_douban_id'], '1234');
    expect(work['vod_actor'], '张三');
    expect(work['type_name'], '电视剧');
    expect(work['vod_total'], 18);
    expect(jsonEncode(lists), isNot(contains('private')));
    expect(lists['短片'], hasLength(1));
    expect(() => readBoards('{"data":[]}'), throwsFormatException);
    expect(() => readBoards('{"list":[{"name":""}]}'), throwsFormatException);
  });
  test('榜单分频道、全拼简拼、演员筛选和时间排序', () {
    final works = readBoards(data)['口碑']!;
    expect(title(rankWorks(works, Ranking.score).first), '风');
    expect(title(rankWorks(works, Ranking.recent).first), '星海');
    expect(title(rankWorks(works, Ranking.picks, channel: '电影').single), '风');
    for (final q in ['星海', 'xh', 'xinghai', '张三']) {
      expect(title(rankWorks(works, Ranking.picks, query: q).single), '星海');
    }
    expect(
      rankWorks([
        {'vod_score': 'NaN'},
        {'vod_score': 12},
      ], Ranking.score),
      isEmpty,
    );
  });
  test('同名翻拍、不同季与不同条目冲突，即使别名一致也不合并', () {
    final work = readBoards(data)['口碑']!.first;
    final candidate = {'vod_name': '星海 第二季', 'vod_year': 2024};
    expect(matchSubject(work, candidate), WorkMatch.confirmed);
    expect(
      matchSubject(work, {...candidate, 'vod_name': '星海 S02'}),
      WorkMatch.confirmed,
    );
    expect(matchSubject(work, {'vod_name': '星海 S02'}), WorkMatch.tentative);
    expect(
      matchSubject(work, {...candidate, 'vod_name': '星海'}),
      WorkMatch.tentative,
    );
    expect(
      matchSubject(work, {...candidate, 'vod_douban_id': '5678'}),
      WorkMatch.different,
    );
    expect(
      matchSubject(work, {...candidate, 'vod_year': 2020}),
      WorkMatch.different,
    );
    expect(
      matchSubject(work, {...candidate, 'vod_name': '星海 第十一季'}),
      WorkMatch.different,
    );
    expect(
      matchSubject(work, {'vod_name': '新译名', 'vod_douban_id': 1234}),
      WorkMatch.confirmed,
    );
    expect(
      matchSubject(work, {'vod_name': '解说', 'vod_douban_id': 1234}),
      WorkMatch.different,
    );
  });
  test('多站栏目交错，去重与隐藏片花不改变其他站点的推荐顺序', () {
    J entry(String id, String name) => {
      'site': {'uid': id},
      'vod_id': name,
      'vod_name': name,
    };
    final result = combineShelves([
      [entry('a', '第一部'), entry('a', '第二部'), entry('a', '预告片')],
      [entry('b', '浮光'), entry('b', '第一部'), entry('b', '长风')],
    ]);
    expect(result.map(title), ['第一部', '浮光', '第二部', '长风']);
    expect(result.first['alternates'], hasLength(2));
  });
  test('本地和远程片单按需读取，禁止明文发送令牌，详情二次确认年份', () async {
    final tmp = await Directory.systemTemp.createTemp();
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}/test.json');
    await file.writeAsString(data);
    final box = Box();
    final scope = RequestScope();
    expect((await box.boards(file.path, '', scope)).length, 2);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var hits = 0;
    server.listen((r) async {
      hits++;
      r.response.headers.contentType = ContentType.json;
      r.response.write(
        r.uri.queryParameters.containsKey('ids')
            ? jsonEncode({
                'list': [
                  {'vod_id': '1', 'vod_name': '星海', 'vod_year': 1999},
                ],
              })
            : data,
      );
      await r.response.close();
    });
    final origin = 'http://127.0.0.1:${server.port}';
    await expectLater(
      box.boards(origin, 'not-for-http', scope),
      throwsFormatException,
    );
    expect(hits, 0);
    expect((await box.boards(origin, '', scope)).keys, ['口碑', '短片']);
    await expectLater(
      box.details({
        'site': {'uid': 'a', 'api': origin},
        'vod_id': '1',
        'vod_name': '星海',
        '_subject': {'vod_name': '星海', 'vod_year': 2024},
      }),
      throwsFormatException,
    );
    scope.cancel();
    await expectLater(
      box.boards(origin, '', scope),
      throwsA(isA<RequestCancelled>()),
    );
    expect(hits, 2);
  });
}
