// Opt-in check of the Windows first-run download in a fresh temporary folder.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:reeltide/player_runtime.dart';

Future<void> main() async {
  if (!Platform.isWindows) throw UnsupportedError('Requires Windows');
  final directory = await Directory.systemTemp.createTemp('ReelTide 组件 ');
  try {
    final runtime = PlayerRuntime(directory, onDiagnostic: stdout.writeln);
    if (runtime.ready) throw StateError('Expected an empty directory');
    var stage = '';
    await runtime.install((name, fraction) {
      if (stage == name) return;
      stage = name;
      stdout.writeln(name);
    });
    if (!runtime.ready) throw StateError('Missing libraries');
    for (final bundle in playerBundles) {
      for (final name in bundle.files) {
        final actual = File('${directory.path}/$name');
        final reference = File('build/windows/x64/runner/Release/$name');
        if (!await reference.exists()) throw StateError('Build Release first');
        if (await sha256.bind(actual.openRead()).first !=
            await sha256.bind(reference.openRead()).first) {
          throw StateError('$name differs from the source build');
        }
        stdout.writeln('OK $name');
      }
    }
    await runtime.install((_, _) => throw StateError('Redundant download'));
    stdout.writeln('PASS');
  } finally {
    await directory.delete(recursive: true);
  }
}
