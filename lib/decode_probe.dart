part of 'main.dart';

typedef DecodeResult = ({
  int elapsed,
  int width,
  int height,
  Uint8List? preview,
});

/// The probe has its own muted output. It never borrows the foreground player
/// or changes its volume, progress, tracks or history.
Future<DecodeResult> decodeProbe(
  ResolvedMedia media, {
  required RequestScope scope,
  bool preview = false,
  Duration limit = const Duration(seconds: 10),
}) async {
  scope.check();
  final player = Player(configuration: const PlayerConfiguration(muted: true));
  final controller = VideoController(player);
  final cancelled = Completer<DecodeResult>();
  void stop() {
    if (!cancelled.isCompleted) {
      cancelled.completeError(const RequestCancelled());
    }
  }

  scope.listen(stop);
  final elapsed = Stopwatch()..start();
  Future<DecodeResult> run() async {
    await player.setVolume(0);
    scope.check();
    await player.open(Media(media.url, httpHeaders: media.headers));
    await controller.waitUntilFirstFrameRendered;
    while (player.state.position.inMilliseconds <= 0 ||
        (player.state.width ?? 0) <= 0 ||
        player.state.buffering) {
      if (elapsed.elapsed >= limit) throw TimeoutException('没有可用画面');
      scope.check();
      await Future<void>.delayed(const Duration(milliseconds: 65));
    }
    final state = player.state;
    final time = elapsed.elapsedMilliseconds;
    scope.check();
    final image = preview ? await player.screenshot() : null;
    if (preview && (image == null || image.isEmpty)) {
      throw const FormatException('未生成预览');
    }
    return (
      elapsed: time,
      width: state.width!,
      height: state.height ?? 0,
      preview: image,
    );
  }

  try {
    return await Future.any([run(), cancelled.future]).timeout(limit);
  } finally {
    scope.unlisten(stop);
    await player.dispose();
  }
}
