import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  const search = FeedRequest('海 风', '', '', 2, false);
  const detail = FeedRequest(
    '',
    '',
    'https://example.invalid/show/1',
    1,
    false,
  );
  const listing =
      '<ul class="all"><li><a href="/show/1"><img data-src="/images/1.png"><b>海风</b></a><em>全两集</em></li></ul>';
  const page =
      '<h1>海风</h1><p>故事</p><h2>甲线</h2><h2>乙线</h2>'
      '<div class="playlist"><a href="/a.mp4">第1集</a><a href="/b.mp4">第2集</a></div>'
      '<div class="playlist"><a href="/c.m3u8">第1集</a></div>';
  test('声明式对象支持注释、引号、多线路、链接占位与分组', () {
    final data = ruleData(r'''// 搜索接口
var rule = {
  host:'https://example.invalid', url:'/channel/fyclass/fypage', searchUrl:'/search?q=**&page=fypage',
  class_name:'电影&连续剧', class_url:'1&2',
  一级:'.all&&li;b&&Text;img&&src;em&&Text;a&&href',搜索:'*',
  二级:{title:'h1&&Text',content:'p&&Text',tabs:'h2',lists:'.playlist:eq(#id) a',},
};''');
    final query = RulePage(data, search, '');
    expect(Uri.parse(query.url).queryParameters, {'q': '海 风', 'page': '2'});
    final result = query.read(listing, search);
    final item = maps(result['list']).single;
    expect(item['vod_id'], detail.ids);
    expect(item['vod_name'], '海风');
    expect(item['vod_pic'], 'https://example.invalid/images/1.png');
    expect(item['vod_remarks'], '全两集');
    expect(result['class'], hasLength(2));
    final full = maps(
      RulePage(data, detail, '').read(page, detail)['list'],
    ).single;
    expect(full['vod_content'], '故事');
    final routes = lines(full);
    expect(routes, hasLength(2));
    expect(routes.first.name, '甲线');
    expect(routes.first.episodes.last.url, 'https://example.invalid/b.mp4');
    expect(routes.last.episodes.single.url, 'https://example.invalid/c.m3u8');
  });
  test('文本字段和 CSS 链式取值', () {
    final cfg = <String, dynamic>{
      '主页url': 'https://example.invalid/',
      '搜索url': '/s/{wd}',
      '数组': '<li>&&</li>',
      '标题': '<b>&&</b>',
      '图片': 'data-src="&&"',
      '链接': 'href="&&"',
      '播放数组': '<div class="playlist">&&</div>',
      '播放列表': '<a &&</a>',
      '播放链接': 'href="&&"',
      '播放标题': '>&&</a>',
    };
    final item = maps(
      RulePage(cfg, search, '').read(listing, search)['list'],
    ).single;
    expect(item['vod_name'], '海风');
    expect(item['vod_id'], detail.ids);
    final parsed = maps(
      RulePage(cfg, detail, '').read(page, detail)['list'],
    ).single;
    expect(lines(parsed).first.episodes.first.name, '第1集');
    final other = <String, dynamic>{
      '搜索链接': '/s?wd={wd}',
      '搜索列表数组规则': '.all&&li',
      '搜索片单标题': 'b&&Text',
      '搜索片单链接': 'a&&href',
      '选集列表数组规则': '.playlist',
      '选集标题': 'Text',
      '选集链接': 'href',
    };
    final result = RulePage(
      other,
      search,
      'https://example.invalid',
    ).read(listing, search);
    expect(maps(result['list']).single['vod_id'], detail.ids);
    expect(
      lines(
        maps(
          RulePage(
            other,
            detail,
            'https://example.invalid',
          ).read(page, detail)['list'],
        ).single,
      ),
      hasLength(2),
    );
  });
  test('嵌套 JSON 列表和详情路径', () {
    final cfg = <String, dynamic>{
      'type': 'json',
      'searchUrl': '/list/{wd}',
      'list': 'data.items',
      'name': 'title',
      'link': 'id',
      'detailUrl': '/detail/{id}',
      'detailName': 'data.title',
      'playList': 'data.groups',
      'tabName': 'name',
      'playItem': 'items',
      'playName': 'ep',
      'playLink': 'file',
    };
    final list = RulePage(
      cfg,
      search,
      'https://example.invalid',
    ).read('{"data":{"items":[{"title":"海风","id":5}]}}', search);
    expect(maps(list['list']).single['vod_id'], '5');
    const item = FeedRequest('', '', '5', 1, false);
    final rule = RulePage(cfg, item, 'https://example.invalid');
    expect(rule.url, 'https://example.invalid/detail/5');
    final full = rule.read(
      '{"data":{"title":"海风","groups":[{"name":"高清","items":[{"ep":"第1集","file":"/1.mp4"}]}]}}',
      item,
    );
    expect(
      lines(maps(full['list']).single).first.episodes.first.url,
      'https://example.invalid/1.mp4',
    );
  });
  test('远程规则和大页面完成搜索、详情、分集，刷新后读取新规则', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final base = 'http://127.0.0.1:${http.port}';
    var field = 'b';
    final cfg = <String, dynamic>{
      'host': base,
      'searchUrl': '/find?wd=**',
      'list': 'li',
      'name': 'b&&Text',
      'link': 'a&&href',
      'playList': '.playlist',
    };
    final markup = listing
        .replaceAll('/show/1', '/show/1;key=ok')
        .replaceAll('</li>', '<i>新版</i></li>');
    http.listen((r) async {
      r.response.headers.contentType = ContentType.html;
      final String response = switch (r.uri.path) {
        '/demo.js' => 'var rule = ${jsonEncode({...cfg, "name": field})};',
        '/find' => markup * 520,
        '/show/1;key=ok' => page,
        '/cms' => jsonEncode({
          'list': [
            {'vod_id': 2, 'vod_name': '远方', 'vod_content': 'x' * 70000},
          ],
        }),
        _ => '',
      };
      r.response.write(response);
      await r.response.close();
    });
    final source = parseConfig(
      jsonEncode({
        'sites': [
          {'type': 3, 'api': 'csp_XBPQ', 'ext': './demo.js'},
          {'type': 'rule', 'api': base, 'rules': cfg},
          {'type': 1, 'api': '$base/cms'},
        ],
      }),
      '$base/sub',
    );
    final box = Box()
      ..data = {
        'sources': [
          {...source, 'path': '$base/sub'},
        ],
      };
    final sites = box.enabled;
    expect(sites, hasLength(3));
    final list = maps((await box.fetch(sites.first, wd: '海风'))['list']);
    expect(list, hasLength(520));
    expect(title(list.first), '海风');
    expect(lines(await box.details(list.first)).first.episodes, hasLength(2));
    field = 'i';
    final updated = await box.fetch(sites.first, wd: '海风', force: true);
    expect(title(maps(updated['list']).first), '新版');
    expect(
      title(maps((await box.fetch(sites[1], wd: '海风'))['list']).first),
      '海风',
    );
    expect(title(maps((await box.fetch(sites.last))['list']).single), '远方');
  });
  test('数据解释器不执行表达式、函数和尾随语句', () {
    for (final text in [
      'var rule={name:fn()}',
      'var rule={};other()',
      '{detail:function(){}}',
      '{a:1+1}',
      '{a:1,',
      '[]',
      '{x:1e9999}',
    ]) {
      expect(() => ruleData(text), throwsFormatException);
    }
    expect(
      () => RulePage(
        {
          'host': 'https://example.invalid',
          'searchUrl': '/',
          'list': 'js:doSomething()',
        },
        search,
        '',
      ),
      throwsFormatException,
    );
    expect(siteIssue({'api': 'csp_Example', 'type': 3}), isNotNull);
  });
}
