import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  late HttpServer server;
  late String origin;
  late Box box;
  late List<({Uri url, J body, String? authorization})> hits;
  setUp(() async {
    box = Box();
    hits = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = 'http://127.0.0.1:${server.port}';
    server.listen((r) async {
      final path = r.uri.path, q = r.uri.queryParameters;
      final body = r.method == 'POST'
          ? jsonDecode(await utf8.decoder.bind(r).join()) as J
          : <String, dynamic>{};
      hits.add((
        url: r.uri,
        body: body,
        authorization: r.headers.value('Authorization'),
      ));
      final res = r.response;
      Object? response;
      final episode = <String, dynamic>{
        'vod_id': 13,
        'vod_name': '海岸',
        'vod_play_from': '高清',
        'vod_play_url': r'第02集$media/2?a=1&b=2',
      };
      switch (path) {
        case '/v3/api/fs/list':
          response = {
            'code': 200,
            'data': {
              'total': 121,
              'content': [
                {'name': '收藏', 'is_dir': true},
                {'name': '冬日时光.mkv', 'is_dir': false},
                {'name': '图集.png'},
              ],
            },
          };
        case '/v3/api/fs/search':
          response = {
            'code': 200,
            'data': {
              'content': [
                {'parent': '/媒体/收藏', 'name': '冬日时光.mkv'},
              ],
            },
          };
        case '/v3/api/fs/get':
          response = {
            'code': 200,
            'data': {
              'raw_url': 'https://storage.invalid/private.mp4?sig=test',
              'name': '冬日时光.mkv',
            },
          };
        case '/v2/api/public/path':
          response = {
            'code': 200,
            'data': {
              'files': [
                {
                  'name': '旧片.mp4',
                  'type': 2,
                  'url': 'https://media.invalid/film.mp4',
                },
              ],
            },
          };
        case '/v2/api/public/search':
          response = {
            'code': 200,
            'data': [
              {'name': '旧片.mp4', 'type': 2},
            ],
          };
        case '/t4':
          response = q.containsKey('play')
              ? {
                  'parse': 0,
                  'header': {'Referer': 'https://media.invalid/'},
                  'url': [
                    '超清',
                    'https://media.invalid/a.mp4',
                    '流畅',
                    'https://media.invalid/b.mp4',
                  ],
                }
              : {
                  'list': [episode],
                };
        case '/cat/detail':
          response = {
            'list': [episode],
          };
        case '/cat/play':
          response = {'url': 'https://media.invalid/direct.m3u8', 'parse': 0};
        case '/app/video_detail':
          response = {
            'data': {
              'vod_id': 13,
              'vod_name': '海岸',
              'vod_play_list': [
                {
                  'name': '高清',
                  'urls': [
                    {'name': '第02集', 'url': 'https://a.invalid/1.mp4'},
                  ],
                },
              ],
            },
          };
        case '/page.html':
          response = '<video><source src="/movie.mp4?a=1&amp;token=2"></video>';
        case '/a':
        case '/b':
          response = {
            'sites': [
              {'name': '海岸', 'key': 'same', 'api': './api'},
            ],
          };
        case '/nested':
          response = {
            'urls': [
              {'url': '/root'},
              {'url': '/b'},
            ],
          };
        default:
          res.statusCode = 404;
      }
      res.write(response is String ? response : jsonEncode(response));
      await res.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
  });
  test('媒体库 v3 目录、搜索、权限及签名链接隔离', () async {
    final site = <String, dynamic>{
      'adapter': 'alist',
      'uid': 'test',
      'api': '$origin/v3',
      'root': '/媒体',
      'token': 'secret',
      'password': 'local',
    };
    final data = await box.fetch(site, pg: 2);
    expect(data['pagecount'], 3);
    expect(data['list'], hasLength(2));
    expect(data['list'][0]['folder'], isTrue);
    expect(hits.first.body['path'], '/媒体');
    expect(hits.first.body['page'], 2);
    expect(hits.first.authorization, 'secret');
    final search = await box.fetch(site, wd: '冬');
    expect(hits.last.body['keywords'], '冬');
    final record = maps(search['list']).single;
    expect(record['vod_id'], '/媒体/收藏/冬日时光.mkv');
    final detail = await box.details(record);
    final line = lines(detail).single;
    final item = await box.media(line.episodes.single, null, detail, line.name);
    expect(Uri.parse(item.url).host, 'storage.invalid');
    expect(
      item.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('authorization')),
    );
    final saved = jsonEncode(libraryEntry(detail));
    for (final key in ['?sig=', 'secret', 'password', 'vod_play_url']) {
      expect(saved, isNot(contains(key)));
    }
    expect(() => libraryPath('/媒体', '/媒体/../x'), throwsFormatException);
    expect(() => libraryPath('/媒体', '/媒体旧/视频'), throwsFormatException);
  });

  test('兼容 v2，只有未找到接口时回退', () async {
    final site = <String, dynamic>{
      'adapter': 'alist',
      'uid': '2',
      'api': '$origin/v2',
    };
    final file = maps((await box.fetch(site))['list']).single;
    expect(hits.first.url.path, '/v2/api/fs/list');
    expect(hits.last.url.path, '/v2/api/public/path');
    expect(
      lines(await box.details(file)).first.episodes.first.url,
      'https://media.invalid/film.mp4',
    );
    expect(
      maps((await box.fetch({...site, 'version': '2'}, wd: '旧'))['list']),
      hasLength(1),
    );
    expect(hits.last.url.path, '/v2/api/public/search');
  });
  test('远程服务转发集标识并保留多档画质和请求头', () async {
    for (final type in ['t4', 'catopen']) {
      final site = {
        'uid': type,
        'adapter': type,
        'api': '$origin/${type == 't4' ? 't4' : 'cat'}',
      };
      final detail = maps((await box.fetch(site, ids: '13'))['list']).single;
      final route = lines(detail).single;
      final variants = <String, ResolvedMedia>{};
      final media = await box.media(
        route.episodes.first,
        null,
        detail,
        route.name,
        qualities: variants,
      );
      if (type == 't4') {
        expect(hits.last.url.queryParameters['play'], 'media/2?a=1&b=2');
        expect(hits.last.url.queryParameters['flag'], '高清');
        expect(media.headers['Referer'], 'https://media.invalid/');
        expect(variants['流畅']?.url, 'https://media.invalid/b.mp4');
      } else {
        expect(hits.last.body['id'], 'media/2?a=1&b=2');
        expect(media.url, 'https://media.invalid/direct.m3u8');
      }
    }
  });
  test('应用详情和 HTML5 媒体标签可转换为直连', () async {
    final data = await box.fetch({
      'uid': 'app',
      'api': '$origin/app',
      'adapter': 'appysv2',
    }, ids: '13');
    expect(
      lines(maps(data['list']).single).first.episodes.first.url,
      'https://a.invalid/1.mp4',
    );
    expect(
      await box.resolve('$origin/page.html', null),
      '$origin/movie.mp4?a=1&token=2',
    );
  });
  test('订阅合并有界且不会访问本地文件，重复站点名仍可区分', () async {
    final data = await box.subscription(
      '{"urls":[{"url":"/a","name":"组一"},{"url":"/a"},{"url":"/nested"},{"url":"file:///local"},{"url":"/missing"}]}',
      '$origin/root',
    );
    expect(data['sites'], hasLength(2));
    expect(maps(data['sites']).map((s) => s['key']).toSet(), hasLength(2));
    expect(maps(data['sites']).first['api'], '$origin/api');
    expect(
      hits.map((e) => e.url.path),
      unorderedEquals(['/a', '/nested', '/b', '/missing']),
    );
    expect(maps(data['sites']).map((s) => s['group']), ['组一', '仓库 2']);
    expect(data['warnings'], hasLength(2));
    await expectLater(
      box.subscription('{"urls":["/root"]}', '$origin/root'),
      throwsFormatException,
    );
  });
  test('媒体转发必须显式选择，完整地址只编码一次且不携带原站令牌', () async {
    final source = <String, dynamic>{
      'path': 'test',
      'sites': [
        {
          'name': '样例',
          'key': 'a',
          'api': '$origin/t4',
          'adapter': 't4',
          'header': {'Authorization': 'upstream'},
        },
      ],
      'parses': [
        {
          'type': 'proxy',
          'url': 'https://gateway.invalid/video?src={url}',
          'header': {'x-gateway': 'ok'},
        },
        {'name': '限其他线路', 'flags': 'B|C', 'url': 'https://other.invalid/?url='},
      ],
    };
    box.data['sources'] = [source];
    final site = box.sites.single;
    final forward = maps(source['parses']).first;
    expect(box.automaticParser(site, 'A'), isNull);
    expect(box.automaticParser(site, 'B')?['name'], '限其他线路');
    expect(mediaProxy(forward), isTrue);
    final variants = <String, ResolvedMedia>{};
    final output = await box.media(
      (name: '1', url: 'item'),
      forward,
      {'site': site},
      'A',
      qualities: variants,
    );
    final uri = Uri.parse(output.url);
    expect(uri.host, 'gateway.invalid');
    expect(uri.queryParameters['src'], 'https://media.invalid/a.mp4');
    expect(output.headers['x-gateway'], 'ok');
    expect(
      output.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('authorization')),
    );
    expect(
      output.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('referer')),
    );
    expect(variants, isEmpty);
    expect(hits.single.url.path, '/t4');
    const signed = 'https://video.invalid/item?id=2&k=%2B+xyz';
    expect(
      Uri.parse(parserEndpoint(forward, signed)).queryParameters['src'],
      signed,
    );
    expect(
      () => parserEndpoint({'url': 'https://a:b@bad.invalid/?url='}, signed),
      throwsFormatException,
    );
    expect(
      () => parserEndpoint(forward, 'file:///test'),
      throwsFormatException,
    );
  });
  test('自动解析按来源隔离，订阅不能用自带字段冒充多仓分区', () async {
    final result = await box.subscription(
      jsonEncode({
        'sites': [
          {
            'name': '本仓',
            'key': 'here',
            'api': '/t4',
            'type': 4,
            '_bundleId': 'spoofed',
          },
        ],
        'parses': [
          {'name': 'only', 'url': '/here?url=', '_bundleId': 'spoofed'},
        ],
        'urls': ['/a', '/nested'],
      }),
      '$origin/index',
    );
    final other = <String, dynamic>{
      'path': 'second',
      'parses': [
        {'name': 'elsewhere', 'url': '$origin/elsewhere?url='},
      ],
    };
    box.data['sources'] = [
      other,
      {...result, 'path': 'first'},
    ];
    final sites = box.enabled;
    expect(sites, hasLength(3));
    expect(sites.first['_bundleId'], isNull);
    expect(box.automaticParser(sites.first, 'a')?['name'], 'only');
    expect(box.automaticParser(sites[1], 'a'), isNull);
    expect(box.automaticParser(sites.last, 'a'), isNull);
    expect(sites.last['_bundleId'], isNot(sites[1]['_bundleId']));
    expect(
      box.automaticParser({'source': 'second', 'manual': true}, 'a'),
      isNull,
    );
  });
  test('HLS 变体只向同源传递自定义头', () {
    final list = hlsQualities(
      '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720\nlow/a.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=4800000,RESOLUTION=1920x1080\nhttps://other.invalid/hi.m3u8',
      'https://a.invalid/root/list.m3u8',
      {'cookie': 'abc'},
    );
    expect(list['720p · 1200 kb/s']?.url, 'https://a.invalid/root/low/a.m3u8');
    expect(list.values.first.headers['cookie'], 'abc');
    expect(list.values.last.headers, isEmpty);
  });
}
