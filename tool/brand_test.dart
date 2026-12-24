// Run explicitly with flutter test tool/brand_test.dart.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:reeltide/brand.dart';

Future<Uint8List> mark(int px) async {
  final recorder = ui.PictureRecorder();
  const TideMark().paint(ui.Canvas(recorder), ui.Size.square(px.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(px, px);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return png!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Export application mark and multi-resolution Windows icon', () async {
    const sizes = [16, 24, 32, 48, 64, 128, 256];
    final pngs = [for (final px in sizes) await mark(px)];
    final header = ByteData(6 + sizes.length * 16);
    header.setUint16(2, 1, Endian.little);
    header.setUint16(4, sizes.length, Endian.little);
    int offset = header.lengthInBytes;
    for (final (i, size) in sizes.indexed) {
      final n = 6 + 16 * i;
      header.setUint8(n, size % 256);
      header.setUint8(n + 1, size % 256);
      header.setUint16(n + 4, 1, Endian.little);
      header.setUint16(n + 6, 32, Endian.little);
      header.setUint32(n + 8, pngs[i].length, Endian.little);
      header.setUint32(n + 12, offset, Endian.little);
      offset += pngs[i].length;
    }
    final ico = File('windows/runner/resources/app_icon.ico');
    await ico.writeAsBytes([
      ...header.buffer.asUint8List(),
      ...pngs.expand((v) => v),
    ]);
    expect(ico.lengthSync(), offset);
    final asset = File('docs/images/reeltide.png');
    asset.parent.createSync(recursive: true);
    await asset.writeAsBytes(pngs.last);
  });
}
