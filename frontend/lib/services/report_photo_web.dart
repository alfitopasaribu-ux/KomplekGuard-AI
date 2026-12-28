import 'dart:convert';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:web/web.dart' as web;
import 'report_photo_limits.dart';

Future<({Uint8List bytes, String? credentialPhoto})> pickReportBytes(
    XFile file) async {
  final image = web.HTMLImageElement();
  final canvas = web.HTMLCanvasElement();
  try {
    final length = await file.length();
    checkReportPhotoLength(length);
    image.src = file.path;
    await image.decode().toDart.timeout(const Duration(seconds: 15));
    final size = math.max(image.naturalWidth, image.naturalHeight);
    if (size == 0) throw const FormatException(photoReadError);
    final bytes = await encodeReportPhoto((edge, quality) async {
      final scale = math.min(1.0, edge / size);
      canvas.width = math.max(1, (image.naturalWidth * scale).round());
      canvas.height = math.max(1, (image.naturalHeight * scale).round());
      final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D;
      ctx.fillStyle = '#ffffff'.toJS;
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(image, 0, 0, canvas.width, canvas.height);
      final data = canvas.toDataURL('image/jpeg', (quality / 100).toJS);
      if (!data.startsWith('data:image/jpeg;base64,')) {
        throw const FormatException(photoReadError);
      }
      return base64Decode(data.substring(data.indexOf(',') + 1));
    });
    // Original credentials are a separate, consented request. A large
    // original must never accompany the analysis or block visual review.
    String? credentialPhoto;
    final mime = file.mimeType;
    if (length <= maxReportUploadBytes &&
        const ['image/jpeg', 'image/png', 'image/webp'].contains(mime)) {
      try {
        final source = await file.readAsBytes();
        if (source.length <= maxReportUploadBytes &&
            latin1.decode(source).contains('c2pa')) {
          credentialPhoto = 'data:$mime;base64,${base64Encode(source)}';
        }
      } catch (_) {
        // The usable, metadata-free copy is already available.
      }
    }
    return (bytes: bytes, credentialPhoto: credentialPhoto);
  } finally {
    canvas.width = canvas.height = 0;
    image.removeAttribute('src');
    if (file.path.startsWith('blob:')) web.URL.revokeObjectURL(file.path);
  }
}
