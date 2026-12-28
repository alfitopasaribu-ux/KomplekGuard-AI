import 'dart:typed_data';
import 'package:flutter_image_compress/flutter_image_compress.dart'
    show FlutterImageCompress;
import 'package:image_picker/image_picker.dart';
import 'report_photo_limits.dart';

Future<({Uint8List bytes, String? credentialPhoto})> pickReportBytes(
    XFile file) async {
  checkReportPhotoLength(await file.length());
  final input = await file.readAsBytes();
  checkReportPhotoLength(input.length);
  final bytes = await encodeReportPhoto((edge, quality) =>
      FlutterImageCompress.compressWithList(input,
          minWidth: edge, minHeight: edge, quality: quality, keepExif: false));
  return (bytes: bytes, credentialPhoto: null);
}
