part of 'main.dart';

/// Only the active player performs seeks. The operation can be invalidated by
/// a new episode, dismissal, opening timeout or an explicit route change.
class _Timeline {
  static Future<FrameSample?> capture(Player player) async {
    final s = player.state;
    final at = s.position.inMilliseconds, duration = s.duration.inMilliseconds;
    final width = s.width ?? 0, height = s.height ?? 0;
    if (at < 1200 || duration <= at || width * height > 9000000) return null;
    try {
      final raw = await player
          .screenshot(format: null)
          .timeout(const Duration(milliseconds: 400));
      if (raw == null) return null;
      return FrameSample.fromBgra(raw, width, height, at, duration);
    } catch (_) {
      return null;
    }
  }

  static Future<int> align(
    Player player,
    FrameSample ref,
    bool Function() valid,
  ) async {
    final clock = Stopwatch()..start();
    bool active() => valid() && clock.elapsedMilliseconds < 2200;
    final native = player.platform;
    if (native is! NativePlayer) return 0;
    final scores = <int, double>{};
    var moved = false;
    try {
      while (active() &&
          (player.state.width == null ||
              player.state.duration == Duration.zero)) {
        await Future<void>.delayed(const Duration(milliseconds: 45));
      }
      final duration = player.state.duration.inMilliseconds;
      if (!active() ||
          duration <= ref.milliseconds + 500 ||
          await native.getProperty('seekable') != 'yes') {
        return 0;
      }
      for (final at in ref.candidates(duration)) {
        if (!active()) break;
        await player.seek(Duration(milliseconds: at));
        moved = true;
        final start = clock.elapsedMilliseconds;
        var located = false;
        while (active() && clock.elapsedMilliseconds - start < 430) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (!active()) break;
          final t = double.tryParse(await native.getProperty('time-pos'));
          if (t != null &&
              (t * 1000 - at).abs() < 210 &&
              await native.getProperty('seeking') == 'no' &&
              !player.state.buffering) {
            located = true;
            break;
          }
        }
        if (!active()) break;
        if (!located) continue;
        final sample = await capture(player);
        if (sample == null) continue;
        final distance = ref.distance(sample);
        scores[at] = distance;
        if (at == ref.milliseconds && distance < 3) break;
        if (scores.length >= 2 && distance < 2 && ref.closest(scores) == at) {
          break;
        }
      }
    } catch (_) {
      scores.clear();
    }
    if (!valid() || !moved) return 0;
    final chosen = ref.closest(scores);
    try {
      await player.seek(Duration(milliseconds: chosen));
      return chosen - ref.milliseconds;
    } catch (_) {
      return 0;
    }
  }
}

class _RateSampler {
  final governor = RateGovernor();
  final clock = Stopwatch()..start();
  bool busy = false;
  void reset(double rate) {
    governor.reset(rate);
    clock.reset();
  }

  Future<double?> poll(Player player, bool Function() valid) async {
    final n = player.platform;
    if (n is! NativePlayer || governor.requested <= 1 || busy) return null;
    if (!player.state.playing || player.state.buffering) {
      governor.clearSamples();
      clock.reset();
      return null;
    }
    if (clock.elapsedMilliseconds < 3000) return null;
    final elapsed = clock.elapsedMilliseconds / 1000;
    clock.reset();
    busy = true;
    try {
      final dropped = int.tryParse(await n.getProperty('frame-drop-count'));
      final decoder = int.tryParse(
        await n.getProperty('decoder-frame-drop-count'),
      );
      final fps = double.tryParse(await n.getProperty('container-fps'));
      if (!valid() || fps == null || dropped == null && decoder == null) {
        return null;
      }
      return governor.sample(
        (dropped ?? 0) + (decoder ?? 0),
        fps: fps,
        seconds: elapsed,
      );
    } catch (_) {
      return null;
    } finally {
      busy = false;
    }
  }
}
