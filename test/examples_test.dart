import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('接入指南中的订阅、榜单、规则、节目单和字幕示例可直接读取', () {
    final guide = File('docs/sources.md').readAsStringSync();
    final samples = RegExp(
      r'```(json|m3u)\s*\r?\n([\s\S]*?)\r?\n```',
    ).allMatches(guide);
    final covered = <String>{};
    const base = 'https://example.invalid/index.json';
    for (final snippet in samples) {
      final raw = snippet[2]!;
      if (snippet[1] == 'm3u') {
        final sample = readPlaylist(raw);
        final station = sample.stations.values.single;
        expect(station.id, 'sea');
        expect(station.replay, contains('{utc}'));
        expect(sample.schedules.single, endsWith('.xml.gz'));
        covered.add('live');
        continue;
      }
      final obj = jsonDecode(raw) as J;
      if (obj.containsKey('sites')) {
        final config = parseConfig(raw, base);
        expect(maps(config['sites']).map(classify), [
          SiteKind.cms,
          SiteKind.remote,
          SiteKind.alist,
        ]);
        expect(maps(config['sites']).map(siteIssue), everyElement(isNull));
        final proxy = maps(config['parses']).last;
        expect(mediaProxy(proxy), isTrue);
        expect(
          Uri.parse(parserEndpoint(proxy, base)).queryParameters['src'],
          base,
        );
        covered.add('subscription');
      } else if (obj.containsKey('urls')) {
        expect(
          maps(obj['urls']).map((e) => web(str(e['url']))),
          everyElement(isTrue),
        );
        covered.add('bundle');
      } else if (obj.containsKey('searchUrl')) {
        const query = FeedRequest('海风', '', '', 1, false);
        final rule = RulePage(ruleData(raw), query, '');
        expect(Uri.parse(rule.url).queryParameters['q'], '海风');
        final result = rule.read(
          '<ul class="all"><li><a href="/a">海风</a></li></ul>',
          query,
        );
        expect(title(maps(result['list']).single), '海风');
        const detail = FeedRequest(
          '',
          '',
          'https://catalog.invalid/a',
          1,
          false,
        );
        final full = RulePage(obj, detail, '').read(
          '<h1>海风</h1><h2>高清</h2><div class="playlist"><a href="1.mp4">正片</a></div>',
          detail,
        );
        expect(
          lines(maps(full['list']).single).single.episodes.single.url,
          'https://catalog.invalid/1.mp4',
        );
        covered.add('rule');
      } else if (obj.containsKey('channels')) {
        final board = readBoards(raw);
        expect(board.values.single.single['vod_total'], 36);
        covered.add('board');
      } else if (obj.containsKey('epg_data')) {
        expect(parseGuide(raw).forStation('sea').single.title, '海洋世界');
        covered.add('epg');
      } else if (obj.containsKey('comments')) {
        expect(parseBullets(raw).single.time, 2500);
        covered.add('comments');
      } else if (obj.containsKey('list')) {
        expect(
          matchingFiles(raw, base).single.url,
          'https://example.invalid/zh.srt',
        );
        covered.add('captions');
      }
    }
    expect(
      covered,
      containsAll([
        'subscription',
        'bundle',
        'rule',
        'board',
        'live',
        'epg',
        'captions',
        'comments',
      ]),
    );
  });
}
