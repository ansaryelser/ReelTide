import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/core.dart';

void main() {
  test('low detail and ambiguous frames never move the timeline', () {
    final data = Uint8List(320 * 180 * 4);
    FrameSample? capture() =>
        FrameSample.fromBgra(data, 320, 180, 720000, 1800000);
    expect(capture(), isNull);
    for (int i = 0; i < data.length; i++) {
      data[i] = i ~/ 256 % 255;
    }
    final sample = capture()!;
    expect(sample.distance(capture()!), 0);
    expect(sample.candidates(1815000), contains(735000));
    expect(sample.closest({720000: 13.0, 735000: 2.0}), 735000);
    expect(sample.closest({720000: 3.0, 735000: 2.0}), 720000);
    expect(sample.closest({735000: 2.0}), 720000);
    expect(sample.closest({720000: 35.0, 735000: 20.0}), 720000);
  });

  test('frame rate reacts to sustained drops and recovers gradually', () {
    final governor = RateGovernor()..reset(1.5);
    double? window(int frames) => governor.sample(frames, fps: 24, seconds: 3);
    expect(window(1), isNull);
    expect(window(20), isNull);
    expect(window(20), isNull);
    expect(window(55), isNull);
    expect(window(78), 1.25);
    expect(window(78), isNull);
    expect(window(78), isNull);
    expect(window(78), isNull);
    expect(window(78), 1.5);
    governor.reset(.75);
    window(0);
    window(120);
    window(240);
    expect(governor.actual, .75);
    governor.reset(2);
    window(0);
    window(120);
    governor.clearSamples();
    expect(window(240), isNull);
    expect(governor.actual, 2);
  });
}
