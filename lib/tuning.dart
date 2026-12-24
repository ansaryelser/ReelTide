part of 'core.dart';

/// Small in-memory luminance samples. No image is persisted or transmitted.
/// Ignore the edges, subtitles and low-detail shots (black fades, white cards).
class FrameSample {
  final Uint8List pixels;
  final int milliseconds, duration;
  FrameSample._(this.pixels, this.milliseconds, this.duration);

  static FrameSample? fromBgra(
    Uint8List data,
    int w,
    int h,
    int at,
    int duration,
  ) {
    if (w < 48 || h < 32 || data.length % h != 0) return null;
    final stride = data.length ~/ h;
    if (stride < 4 * w || stride > 4 * w + 512) return null;
    final values = Uint8List(24 * 12);
    var total = 0, squares = 0;
    for (int row = 0; row < 12; row++) {
      final y = (row + 2) * h ~/ 16;
      for (int col = 0; col < 24; col++) {
        final x = (col + 2) * w ~/ 28;
        int luma = 0;
        for (final delta in [0, 4, stride, stride + 4]) {
          final offset = stride * y + x * 4 + delta;
          luma +=
              data[offset] * 29 +
              data[offset + 1] * 150 +
              data[offset + 2] * 77;
        }
        final value = luma >> 10;
        total += value;
        squares += value * value;
        values[row * 24 + col] = value;
      }
    }
    final mean = total / values.length;
    if (squares / values.length - mean * mean < 180) return null;
    return FrameSample._(values, at, duration);
  }

  double distance(FrameSample other) {
    int sum = 0;
    for (var i = 0; i < pixels.length; i++) {
      sum += (pixels[i] - other.pixels[i]).abs();
    }
    return sum / pixels.length;
  }

  Iterable<int> candidates(int nextLength) {
    final diff = nextLength - duration;
    return {
          0,
          if (diff.abs() >= 750 && diff.abs() <= 120000) diff,
          -3000,
          3000,
          -10000,
          10000,
        }
        .map((offset) => milliseconds + offset)
        .where((at) => at >= 200 && at + 700 < nextLength);
  }

  int closest(Map<int, double> scores) {
    final ordered = scores.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    if (ordered.length < 2 ||
        ordered.first.value > 10 ||
        ordered[1].value - ordered.first.value < 2.0) {
      return milliseconds;
    }
    return ordered.first.key;
  }
}

/// A single burst of dropped frames during seeking shouldn't change playback
/// speed. Reduce by one step only after consecutive bad windows, and wait for
/// four quiet windows before increasing it again.
class RateGovernor {
  int? _last;
  int _high = 0, _steady = 0;
  double requested = 1, actual = 1;
  void reset(double rate) {
    requested = actual = rate;
    clearSamples();
  }

  void clearSamples() {
    _last = null;
    _high = _steady = 0;
  }

  double? sample(int count, {required double fps, required double seconds}) {
    final old = _last;
    _last = count;
    if (old == null ||
        count < old ||
        requested <= 1 ||
        fps <= 0 ||
        seconds <= 0) {
      _high = _steady = 0;
      return null;
    }
    final ratio = (count - old) / (fps * seconds * actual);
    _high = ratio > 0.09 ? _high + 1 : 0;
    _steady = ratio < 0.015 ? _steady + 1 : 0;
    if (_high >= 2 && actual > 1) {
      _high = _steady = 0;
      return actual = (actual - 0.25).clamp(1, requested);
    }
    if (_steady >= 4 && actual < requested) {
      _high = _steady = 0;
      return actual = (actual + 0.25).clamp(1, requested);
    }
    return null;
  }
}
