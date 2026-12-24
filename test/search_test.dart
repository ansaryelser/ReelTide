import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('本地输入支持全拼、首字母、原名并保留有歧义的输入', () {
    final terms = ['潮汐来信', '明日之城', '明日之春', 'Deep Blue', '未知 · 2026'];
    final index = TitleIndex();
    expect(index.suggestions('chaoxilaixin', terms), ['潮汐来信']);
    expect(index.suggestions('cxlx', terms), ['潮汐来信']);
    expect(index.suggestions('明日', terms), ['明日之城', '明日之春']);
    expect(index.suggestions('deepblu', terms), ['Deep Blue']);
    expect(index.expanded('MRZC', terms), 'MRZC');
    expect(index.expanded('cxlx', terms), '潮汐来信');
    expect(index.matches('未知 · 2026', 'wz2026'), isTrue);
    expect(index.matches('未知 · 2026', '未知2026'), isTrue);
  });
  test('站点搜索范围先过滤禁搜，再判断订阅和分组', () {
    final all = <J>[
      for (final k in ['a', 'b', 'c', 'd', 'e'])
        {
          'uid': k,
          'group': k == 'c' ? 'B' : 'A',
          'source': k == 'd' ? 'second' : 'first',
          'searchable': k == 'e' ? 0 : 1,
        },
    ];
    expect(searchSites(all, SearchRange.all, '').length, 4);
    expect(searchSites(all, SearchRange.group, 'b'), all.take(2));
    expect(searchSites(all, SearchRange.site, 'c').single['uid'], 'c');
    expect(searchSites(all, SearchRange.site, 'e'), isEmpty);
    expect(searchSites(all, SearchRange.group, 'gone'), isEmpty);
  });
}
