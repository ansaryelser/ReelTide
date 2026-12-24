import 'dart:io';

const mpvLibrary = 'libmpv-2.dll';
const playerLibraries = [mpvLibrary, 'libEGL.dll', 'libGLESv2.dll', 'zlib.dll'];

/// Report incomplete extractions before Windows resolves the video plugin.
/// Verify official DLL hashes when packaging, not here. Users can substitute
/// compatible builds without modifying the application.
String playerLibraryPath(Directory directory) {
  final missing = <String>[];
  for (final name in [...playerLibraries, 'media_kit_video_plugin.dll']) {
    final file = File.fromUri(directory.uri.resolve(name));
    final info = file.statSync();
    if (info.type != FileSystemEntityType.file || info.size == 0) {
      missing.add(name);
    }
  }
  if (missing.isNotEmpty) {
    throw FileSystemException('缺少或无法读取 ${missing.join('、')}');
  }
  return File.fromUri(directory.absolute.uri.resolve(mpvLibrary)).path;
}
