part of 'main.dart';

/// Keep the pooled Flutter loader for public art. Requests with additional
/// headers use the same redirect policy as playlists and media probes.
ImageProvider _art(
  String url,
  int width, {
  J? item,
  Map<String, String>? extra,
}) {
  final site = item?['site'];
  final headers = <String, String>{
    ...box.headers(url),
    if (site is J) ...siteHeaders(site, url),
    ...?extra,
  };
  final ImageProvider provider =
      headers.keys.every((k) => k.toLowerCase() == 'user-agent')
      ? NetworkImage(url, headers: headers)
      : _PrivateArt(url, Map.unmodifiable(headers));
  return ResizeImage.resizeIfNeeded(width, null, provider);
}

class _PrivateArt extends ImageProvider<_PrivateArt> {
  final String url;
  final Map<String, String> headers;
  const _PrivateArt(this.url, this.headers);
  @override
  Future<_PrivateArt> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _PrivateArt key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: key._codec(decode), scale: 1);

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    try {
      final bytes = await box.artwork(url, headers);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      throw const FormatException('图片暂时不可用');
    }
  }

  @override
  int get hashCode => Object.hash(
    url,
    Object.hashAllUnordered(
      headers.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
  @override
  bool operator ==(Object other) =>
      other is _PrivateArt &&
      other.url == url &&
      mapEquals(headers, other.headers);
  @override
  String toString() => '授权图片';
}
