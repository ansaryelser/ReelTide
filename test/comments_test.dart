import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('字幕支持格式化数组和多层列表，长响应在后台处理，ASS 直接加载', () async {
    const base = 'https://sample.invalid/redirect/index.json';
    final files = await matchChoices(
      '[\n  {"name":"中英","file":"./dual.vtt"}\n]',
      base,
    );
    expect(files.single.url, 'https://sample.invalid/redirect/dual.vtt');
    final nested = await matchChoices(
      '{"padding":"${"a" * 65000}","data":{"results":[{"url":"../zh.srt"}]}}',
      base,
    );
    expect(nested.single.url, 'https://sample.invalid/zh.srt');
    expect(await matchChoices('[Script Info]\nTitle: 海风', base), isEmpty);
    expect(
      await matchChoices('[{"p":"0.5,1,123,1","m":"test"}]', base),
      isEmpty,
    );
  });
  test('XML、JSON、ASS 按时间排序去重并识别颜色、固定位置与转义', () {
    final xml = parseBullets(
      '<i><d p="2.5,4,23,255">浪 &amp; 花</d><d p="0,5,23,1">第一条</d></i>',
    );
    expect(xml.first.style, BulletStyle.top);
    expect(xml.last.text, '浪 & 花');
    expect(xml.last.style, BulletStyle.bottom);
    expect(xml.last.time, 2500);
    expect(xml.last.color, 255);
    final json = parseBullets(
      '{"comments":[{"m":"test","p":"0.5,1,123,1"},{"text":"二","color":"#fefefe","progress":66},{"time":0.5,"text":"test"}]}',
    );
    expect(json, hasLength(2));
    expect(json.last.color, 123);
    expect(json.first.time, 66);
    expect(json.first.color, 0xfefefe);
    final ass = parseBullets(
      r'[Events]'
      '\n'
      r'Dialogue: 0,0:01:02.35,0:01:06.00,Default,,0,0,0,,{\an8\c&H0033FF&}第一行\N第二行,a',
    );
    expect(ass.single.color, 0xff3300);
    expect(ass.single.time, 62350);
    expect(ass.single.text, '第一行 第二行,a');
    expect(ass.single.style, BulletStyle.top);
    expect(() => parseBullets('[{"m":"无时间"}]'), throwsFormatException);
    expect(() => parseBullets('[]'), throwsFormatException);
    expect(() => parseBullets('<!DOCTYPE i><i/>'), throwsFormatException);
  });
  test('屏蔽词和显示范围容错', () {
    final p = BulletPreferences.read({
      'words': '无关, SPAM ，广告',
      'region': 'NaN',
      'size': 700,
      'opacity': -1,
    });
    expect(p.region, .5);
    expect(p.size, 48);
    expect(p.opacity, .15);
    expect(
      p.allows(const Bullet(20, '不要发 Spam', 0xffffff, BulletStyle.scroll)),
      isFalse,
    );
    expect(
      p.allows(const Bullet(20, '在这里', 0xffffff, BulletStyle.scroll)),
      isTrue,
    );
  });
  test('在线匹配仅插入选择的字段，保留查询参数编码并拒绝本机文件', () {
    final uri = matchEndpoint(
      'https://search.invalid/?q={title}&e={episode}&n={number}&y={year}',
      {'vod_name': '冬 & 春', 'vod_year': '2025'},
      '第 08 集',
    );
    expect(Uri.parse(uri).queryParameters, {
      'q': '冬 & 春',
      'e': '第 08 集',
      'n': '8',
      'y': '2025',
    });
    expect(
      () => matchEndpoint('file:///data', null, '1'),
      throwsFormatException,
    );
    final files = matchingFiles(
      '{"list":[{"name":"中文","url":"/zh.srt"},{"url":"file:///x"}]}',
      uri,
    );
    expect(files.single.url, 'https://search.invalid/zh.srt');
  });
}
