import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;

// As in ImagePicker, export a resized canvas, without device metadata. Keep
// the signed original in memory only for a separate, consented source check.
Future<({Uint8List bytes, String? credentialPhoto})> pickReportBytes(
    XFile file) async {
  final image = web.HTMLImageElement()..src = file.path;
  try {
    await image.decode().toDart.timeout(const Duration(seconds: 15));
    final size = math.max(image.naturalWidth, image.naturalHeight);
    if (size == 0) throw const FormatException('Gambar kosong');
    final scale = math.min(1.0, 1280 / size);
    final canvas = web.HTMLCanvasElement()
      ..width = math.max(1, (image.naturalWidth * scale).round())
      ..height = math.max(1, (image.naturalHeight * scale).round());
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    ctx.fillStyle = '#ffffff'.toJS;
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
    final data = canvas.toDataURL('image/jpeg', 0.82.toJS);
    final bytes = base64Decode(data.substring(data.indexOf(',') + 1));
    String? credentialPhoto;
    final mime = file.mimeType;
    if (const ['image/jpeg', 'image/png', 'image/webp'].contains(mime) &&
        await file.length() <= 2000000) {
      final source = await file.readAsBytes();
      if (latin1.decode(source).contains('c2pa')) {
        credentialPhoto = 'data:$mime;base64,${base64Encode(source)}';
      }
    }
    return (bytes: bytes, credentialPhoto: credentialPhoto);
  } finally {
    if (file.path.startsWith('blob:')) web.URL.revokeObjectURL(file.path);
  }
}
