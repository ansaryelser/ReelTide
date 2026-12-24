import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  Line line(String name, List<String> names) => (
    name: name,
    episodes: [for (final n in names) (name: n, url: 'https://localhost/$n')],
  );
  final a = line('a', ['第07集', '第08集', '第10集']);
  final b = line('b', ['10', '09', '07']);
  final c = line('c', ['EP09', 'EP08', 'EP07']);
  final plan = RoutePlan([a, b, c], ['a', 'b', 'c'], 'w', RouteMemory());

  test(
    'missing, duplicate and reversed episodes are never matched by position',
    () {
      expect(plan.find('第 8 集', prefer: 0, excluded: {0}), (line: 2, index: 1));
      expect(plan.find('第8集', prefer: 0, excluded: {0, 2}), isNull);
      expect(plan.find('EP8', prefer: 0, excluded: {0}, pinned: true), isNull);
      expect(plan.adjacent(0, 1, 1, pinned: true), isNull);
      expect(plan.catalogue(0), [
        (line: 0, index: 0),
        (line: 0, index: 1),
        (line: 1, index: 1),
        (line: 0, index: 2),
      ]);
      expect(plan.catalogue(2, total: 8), [
        (line: 2, index: 2),
        (line: 2, index: 1),
      ]);
      expect(plan.adjacent(0, 1, 1), (line: 1, index: 1));
      expect(plan.adjacent(1, 1, 1), (line: 1, index: 0));
      expect(plan.adjacent(1, 1, -1), (line: 0, index: 1));
      expect(exactEpisode(line('d', ['8', 'EP8']).episodes, '第8集'), isNull);
      expect(episodeKey('S03E08'), isNot(episodeKey('第08集')));
      expect(episodeKey('S03E08'), equals(episodeKey('s3e8')));
      expect(episodeKey('第8集预告'), isNot(episodeKey('8')));
      expect(episodeKey('1080P'), episodeKey('正片'));
      expect(
        catalogueNumbers([
          a,
          b,
          line('x', ['11', 'EP11', '200', '预告']),
        ], total: 12),
        [7, 8, 9, 10],
      );
    },
  );
  test(
    'only successful routes earn preference; pins, stalls, history and remakes are isolated',
    () {
      final m = RouteMemory();
      final p = RoutePlan([a, b, c], ['a', 'b', 'c'], 'work', m);
      expect(m.preferred('work'), isNull);
      m.success('work', 'c', 400);
      m.success('work', 'b', 100, remember: false);
      expect(p.ranked().first, 2);
      m.failure('work', 'c', stalled: true);
      expect(m.preferred('work'), isNull);
      expect(p.ranked().first, 1);
      expect(m.stats('c')?.stalls, 1);
      for (var i = 0; i < 540; i++) {
        m.success('w$i', 'r$i', 1);
      }
      expect(m.preferred('w1'), isNull);
      expect(m.stats('a'), isNull);
      final x = <String, dynamic>{
        'vod_name': '回声',
        'vod_year': '2024',
        'vod_id': '1',
        'site': {'uid': 'A'},
      };
      final y = <String, dynamic>{
        ...x,
        'site': {'uid': 'B'},
      };
      final z = <String, dynamic>{
        ...x,
        'site': {'uid': 'C'},
        'vod_year': '2000',
      };
      expect(sameWork(x, y), isFalse);
      final group = mergeVideos([x, y, z]);
      expect(group, hasLength(2));
      expect(sameWork(group.first, y), isTrue);
      expect(sameWork(group.first, z), isFalse);
      expect(
        compatibleWork({...x, 'vod_season': 1}, {...y, 'vod_season': 2}),
        isFalse,
      );
      expect(
        compatibleWork({...x, 'type_name': '电影'}, {...y, 'type_name': '电视剧'}),
        isFalse,
      );
      expect(workKey(group.first), workKey(mergeVideos([y, x]).first));
      final dir = Directory.systemTemp.createTempSync('reeltide-history');
      addTearDown(() => dir.deleteSync(recursive: true));
      final box = Box()..file = File('${dir.path}/data.json');
      box.record('history', {
        ...group.first,
        'episode': 'EP08',
        'position': 720,
      });
      expect(resumeSeconds(box.find('history', y), a.episodes[1]), 720);
      expect(box.find('history', z), isNull);
      box.record('history', {...y, 'episode': 'EP09', 'position': 120});
      expect(box.data['history'], hasLength(1));
      box.record('history', z);
      expect(box.data['history'], hasLength(2));
    },
  );
  test('孤立高集号按站点去重，保留独立站点佐证、明确总数和长剧的连续片段', () {
    final l1 = line('一', ['1', '2', '3', '1080', '第4集预告']);
    final l2 = line('二', ['EP3', 'EP2', 'EP1', '1080']);
    final p = RoutePlan(
      [l1, l2],
      ['a', 'b'],
      'work',
      RouteMemory(),
      sources: ['一站', '一站'],
    );
    expect(p.catalogue(0), hasLength(3));
    expect(p.catalogue(0, total: 1080), hasLength(4));
    expect(
      RoutePlan(
        [l1, l2],
        ['a', 'b'],
        'work',
        RouteMemory(),
        sources: ['一站', '二站'],
      ).catalogue(0),
      hasLength(4),
    );
    expect(
      catalogueNumbers([
        line('长剧', ['1', '2', '801', '802', '803', '804']),
      ]),
      [1, 2, 801, 802, 803, 804],
    );
    expect(l1.episodes.last.name, '第4集预告');
  });
  test('自动连播与预取不会将花絮、预告、不同季或超出已知总数的记录当作正片', () {
    final p = RoutePlan(
      [
        line('单片', ['正片', '预告']),
        line('电视剧', ['S02E05', 'S02E06', 'S03E01']),
      ],
      ['a', 'b'],
      'example',
      RouteMemory(),
    );
    expect(p.adjacent(0, 0, 1, automatic: true), isNull);
    expect(p.adjacent(0, 0, 1), (line: 0, index: 1));
    expect(p.adjacent(1, 0, 1, automatic: true, total: 5), isNull);
    expect(p.adjacent(1, 0, 1, automatic: true, total: 6), (line: 1, index: 1));
    expect(p.adjacent(1, 1, 1, automatic: true, total: 6), isNull);
  });

  test('one reconnect for transient errors, no loops for permanent errors', () {
    final r = RetryBudget();
    expect(r.allowReconnect(0, PlayFailure.offline), isTrue);
    expect(r.allowReconnect(0, PlayFailure.stalled), isFalse);
    expect(
      r.allowReconnect(1, playbackFailure(const HttpException('HTTP 403'))),
      isFalse,
    );
    expect(
      r.allowReconnect(1, playbackFailure(const HttpException('HTTP 404'))),
      isFalse,
    );
    expect(r.allowReconnect(1, PlayFailure.timeout), isTrue);
    r.reset();
    expect(r.allowReconnect(0, PlayFailure.stalled), isTrue);
  });
  test('cue safety and address prefetch boundaries', () {
    final cues = PlaybackCues.read({'skip': true, 'intro': '65', 'outro': 100});
    expect(cues.start(0, 40), 0);
    expect(cues.start(0, 1000), 65);
    expect(cues.start(200, 1000), 200);
    expect(cues.canPreload(869, 1000), isFalse);
    expect(cues.canPreload(870, 1000), isTrue);
    expect(cues.atEnd(900, 1000), isTrue);
    expect(cues.atEnd(0, 0), isFalse);
    expect(PlaybackCues.read({'outro': 12}).atEnd(95, 100), isFalse);
    final n = NextMedia((line: 0, index: 1), 'in', (url: 'url', headers: {}));
    expect(n.matches((line: 0, index: 1), 'in', DateTime.now()), isTrue);
    expect(n.matches((line: 1, index: 1), 'in', DateTime.now()), isFalse);
    expect(
      n.matches(
        (line: 0, index: 1),
        'in',
        DateTime.now().add(const Duration(minutes: 3)),
      ),
      isFalse,
    );
  });
}
