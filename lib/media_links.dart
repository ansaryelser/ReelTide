part of 'core.dart';

typedef Variants = Map<String, ResolvedMedia>;

// Accept only explicit relative paths and recognizable media filenames.
// Opaque episode ids are passed through to the provider unchanged.
String _mediaPath(String base, String path) {
  if (web(path)) return path;
  if (!web(base) || path.isEmpty || path.contains(r'\')) return '';
  final uri = Uri.tryParse(path);
  if (uri == null || uri.hasScheme || uri.userInfo.isNotEmpty) return '';
  if (!path.startsWith('/') &&
      !path.startsWith('./') &&
      !path.startsWith('../') &&
      !mediaFile(uri.path) &&
      !RegExp(r'\.html?$', caseSensitive: false).hasMatch(uri.path)) {
    return '';
  }
  return absolute(base, path);
}

bool usesPlayApi(J site) => const {
  SiteKind.remote,
  SiteKind.cat,
  SiteKind.paired,
}.contains(classify(site));

Map<String, String> returnedHeaders(dynamic value) {
  if (value is String) {
    try {
      return requestHeaders(jsonDecode(value));
    } on FormatException {
      return requestHeaders({
        for (final line in const LineSplitter().convert(value))
          if (line.contains(':'))
            line.split(':').first: line.substring(line.indexOf(':') + 1),
      });
    }
  }
  return requestHeaders(value);
}

String pickMediaPage(String raw, String base) {
  final page = raw.replaceAll(r'\/', '/');
  final document = html.parse(page);
  for (final element in document.querySelectorAll(
    'video[src],video source[src],audio[src],audio source[src],source[src]',
  )) {
    final link = absolute(base, element.attributes['src']);
    if (link.isNotEmpty) return link;
  }
  final match = RegExp(
    r'''https?://[^'"\s<>]+?\.(?:m3u8|mp4|mkv|mpd|flv|webm|ts)(?:\?[^'"\s<>]*)?''',
    caseSensitive: false,
  ).firstMatch(page);
  if (match != null) return match[0]!.replaceAll('&amp;', '&');
  throw const FormatException('页面没有可识别的公开媒体地址');
}

Variants hlsQualities(String raw, String url, Map<String, String> headers) {
  final result = <String, ResolvedMedia>{};
  String? label;
  for (final row in const LineSplitter().convert(raw)) {
    final line = row.trim();
    if (line.startsWith('#EXT-X-STREAM-INF:')) {
      final attrs = _attributes(line);
      final height = str(attrs['resolution']).split('x').last;
      final bitrate = int.tryParse(str(attrs['bandwidth']));
      label = [
        if (height.isNotEmpty) '${height}p',
        if (bitrate != null) '${bitrate ~/ 1000} kb/s',
      ].join(' · ');
    } else if (label != null && line.isNotEmpty && !line.startsWith('#')) {
      final u = absolute(url, line);
      if (web(u)) {
        final same = Uri.parse(url).origin == Uri.parse(u).origin;
        final k = label.isEmpty || result.containsKey(label)
            ? '画质 ${result.length + 1}'
            : label;
        result[k] = (url: u, headers: same ? headers : <String, String>{});
      }
      label = null;
    }
  }
  return result;
}

/// A media proxy streams the result itself. It must be selected by the
/// viewer, and does not receive the upstream site's private headers.
bool mediaProxy(J parser) =>
    str(parser['mode'] ?? parser['type']).toLowerCase() == 'proxy';

String parserEndpoint(J parser, String url) {
  final base = str(parser['url']);
  if (!web(base) ||
      Uri.parse(base).userInfo.isNotEmpty ||
      Uri.parse(base).hasFragment ||
      !web(url) ||
      Uri.parse(url).userInfo.isNotEmpty) {
    throw const FormatException('解析接口或输入地址无效');
  }
  final encoded = Uri.encodeComponent(url);
  final target = base.contains('{url}')
      ? base.replaceAll('{url}', encoded)
      : base + encoded;
  if (!web(target) || Uri.parse(target).origin != Uri.parse(base).origin) {
    throw const FormatException('解析接口的目标主机无效');
  }
  return target;
}

extension PlaybackLinks on Box {
  J? automaticParser(J site, String flag) {
    if (site['source'] == null ||
        site['manual'] == true ||
        classify(site) == SiteKind.paired) {
      return null;
    }
    final source = active.where((e) => e['path'] == site['source']).firstOrNull;
    if (source == null) return null;
    return maps(source['parses']).where((p) {
      if (mediaProxy(p) || str(site['_bundleId']) != str(p['_bundleId'])) {
        return false;
      }
      final tags = p['flags'] ?? (p['ext'] is J ? p['ext']['flag'] : null);
      if (tags is List) return tags.isEmpty || tags.contains(flag);
      final text = str(tags);
      return text.isEmpty || text.split(RegExp(r'[|,，\s]+')).contains(flag);
    }).firstOrNull;
  }

  Future<ResolvedMedia> _links(
    Episode ep,
    J? parser,
    J? video,
    String flag,
    RequestScope? scope,
    Variants? qualities,
  ) async {
    scope?.check();
    final site = video?['site'] is J
        ? video!['site'] as J
        : <String, dynamic>{};
    _checkSite(site);
    final kind = classify(site);
    var url = ep.url;
    var extra = <String, String>{};
    var parse = false, declared = false;
    String? playerPage;
    void unpack(dynamic response, String base) {
      if (response is String && response.trimLeft().startsWith('{')) {
        response = jsonDecode(response);
      }
      final wrapped = response is J
          ? response
          : <String, dynamic>{'url': response};
      final J body = wrapped['data'] is J
          ? {...wrapped, ...wrapped['data']}
          : wrapped;
      final dynamic value = body['url'] ?? body['urls'] ?? body['data'];
      extra = {
        ...returnedHeaders(body['header'] ?? body['headers']),
        ...requestHeaders({
          'User-Agent': body['ua'],
          'Referer': body['referer'],
        }),
      };
      declared = body.containsKey('parse') || body.containsKey('jx');
      parse = str(body['parse']) == '1' || str(body['jx']) == '1';
      if (web(str(body['playUrl']))) playerPage = str(body['playUrl']);
      final candidates = <String, String>{};
      void add(String label, dynamic raw) {
        final path = str(raw);
        final u = _mediaPath(base, path);
        if (!web(u)) return;
        final name = label.isEmpty ? '画质 ${candidates.length + 1}' : label;
        candidates[name] = u;
      }

      if (value is List) {
        for (int i = 0; i < value.length; i++) {
          final entry = value[i];
          if (entry is J) {
            add(
              str(entry['name'] ?? entry['label'] ?? entry['quality']),
              entry['url'],
            );
          } else if (_mediaPath(base, str(entry)).isEmpty &&
              i + 1 < value.length &&
              _mediaPath(base, str(value[i + 1])).isNotEmpty) {
            add(str(entry), value[++i]);
          } else {
            add('', entry);
          }
        }
      } else if (value is J) {
        value.forEach((k, v) => add(k, v));
      } else {
        add('', value);
      }
      if (candidates.isEmpty) {
        throw const FormatException('播放接口未返回可用的 HTTP(S) 地址');
      }
      url = candidates.values.first;
      if (!parse && candidates.length > 1) {
        for (final option in candidates.entries) {
          qualities?[option.key] = (
            url: option.value,
            headers: {...headers(option.value), ...extra},
          );
        }
      }
    }

    if (kind == SiteKind.paired) {
      final response = await grantFor(
        site,
      ).invoke('play', {'id': url, 'flag': flag}, scope);
      unpack(response, '');
    } else if (usesPlayApi(site) && !(site['direct'] == true && web(url))) {
      final base = siteBase(site);
      final cat = kind == SiteKind.cat;
      final endpoint = cat
          ? appendEndpoint(base, 'play')
          : cmsUrl(base, {
              'play': url,
              'flag': flag,
              if (str(site['ext']).isNotEmpty)
                'extend': site['ext'] is String
                    ? str(site['ext'])
                    : jsonEncode(site['ext']),
            });
      var basePage = endpoint;
      final response = await get(
        endpoint,
        scope: scope,
        resolved: (actual) => basePage = actual,
        extra: siteHeaders(site, endpoint),
        post: cat
            ? {
                'id': url,
                'flag': flag,
                'flags': [flag],
              }
            : null,
      );
      unpack(jsonDecode(response), basePage);
    } else if (!web(url)) {
      throw const FormatException('仅支持 HTTP(S) 地址');
    }
    scope?.check();
    if (parser == null && parse && playerPage == null) {
      parser = automaticParser(site, flag);
    }
    if (parser != null) {
      final endpoint = parserEndpoint(parser, url);
      final supplied = returnedHeaders(parser['header'] ?? parser['headers']);
      qualities?.clear();
      if (mediaProxy(parser)) {
        return (url: endpoint, headers: {...headers(endpoint), ...supplied});
      }
      var finalPage = endpoint;
      final raw = await get(
        endpoint,
        resolved: (url) => finalPage = url,
        scope: scope,
        extra: supplied,
      );
      if (raw.trimLeft().startsWith('<')) {
        url = pickMediaPage(raw, finalPage);
        extra = {};
      } else {
        unpack(jsonDecode(raw), finalPage);
      }
    } else if (parse && playerPage != null) {
      final page = playerPage! + Uri.encodeComponent(url);
      var base = page;
      final text = await get(page, scope: scope, resolved: (u) => base = u);
      url = pickMediaPage(text, base);
      extra = {};
    } else if (parse ||
        !declared &&
            RegExp(
              r'\.html?([?#]|$)|/play/',
              caseSensitive: false,
            ).hasMatch(url) &&
            !mediaFile(Uri.parse(url).path)) {
      var base = url;
      final text = await get(
        url,
        scope: scope,
        extra: extra,
        resolved: (u) => base = u,
      );
      final next = pickMediaPage(text, base);
      extra = scopedHeaders(base, next, scopedHeaders(url, base, extra));
      url = next;
    }
    if (!web(url)) throw const FormatException('播放地址无效');
    return (
      url: url,
      headers: {...headers(url), ...siteHeaders(site, url), ...extra},
    );
  }
}
