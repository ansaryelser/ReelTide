// Offline check of the SDK binaries installed by CMake or extracted from a ZIP.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:reeltide/player_runtime.dart';

// Keep these independent of the download cache and application startup.
// A stale runner directory must never silently publish another build.
const _digests = {
  mpvLibrary:
      '899856586476c8ae8b6d5f781196458cca251f1427717742ee232a1299a948a5',
  'libEGL.dll':
      'b2590bd0692f0381fc45c20bf1c7f7f713c9ea19c7ea6bab62efdd1fadc4eaac',
  'libGLESv2.dll':
      '620bb6e38d7ed6c760a0cf4a8eb6a8f64b259b96ff286551cd32cefc6c35ca39',
  'zlib.dll':
      '82d5bf175cf882ac9afc1558b416e674606d055966bc09529076b28a498fc0e4',
};

// The complete tree from the pinned archive, BUILDINFO and windows/licenses.
// Hash a sorted, LF-delimited list of "<sha256>  <relative path>" entries.
const _noticesDigest =
    'bef782637826c915eb25663114b25d5bac13b7b668677ea67e3cbc541f5daf76';

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> verifyPlayerBundle(Directory directory) async {
  final path = playerLibraryPath(directory);
  for (final name in playerLibraries) {
    final file = File.fromUri(directory.uri.resolve(name));
    if (await _digest(file) != _digests[name]) {
      throw StateError('SHA-256 mismatch for $name');
    }
  }

  final licenses = Directory.fromUri(directory.uri.resolve('licenses/'));
  final files = <String, String>{};
  await for (final entry in licenses.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entry is Directory) continue;
    if (entry is! File) throw StateError('Unexpected link in licenses/');
    final name = entry.path
        .substring(licenses.path.length)
        .replaceAll('\\', '/');
    files[name] = await _digest(entry);
  }
  final names = files.keys.toList()..sort();
  final index = names.map((name) => '${files[name]}  $name').join('\n');
  final actual = sha256.convert(utf8.encode(index)).toString();
  if (actual != _noticesDigest) {
    throw StateError('Unexpected license files or build information: $actual');
  }

  final library = DynamicLibrary.open(path);
  try {
    final version = library
        .lookupFunction<UnsignedLong Function(), int Function()>(
          'mpv_client_api_version',
        )();
    if (version >> 16 != 2) {
      throw StateError('Incompatible libmpv API $version');
    }
    stdout.writeln(
      'Verified ${playerLibraries.length} playback DLLs and ${files.length} notices '
      '(libmpv API ${version >> 16}.${version & 0xffff})',
    );
  } finally {
    library.close();
  }
}

Future<void> main(List<String> args) async {
  if (!Platform.isWindows) throw UnsupportedError('Requires Windows');
  final path = args.isEmpty ? 'build/windows/x64/runner/Release' : args.single;
  await verifyPlayerBundle(Directory(path).absolute);
}
