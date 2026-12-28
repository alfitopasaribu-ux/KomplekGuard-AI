import 'dart:typed_data';

// Source size and upload size are distinct. The API also serves lists of
// reports and uses base64 in JSON, so keep each transmitted copy small.
const maxReportSourceBytes = 10 * 1024 * 1024;
const maxReportUploadBytes = 2000000;
const targetReportUploadBytes = 420000;
const reportPhotoPresets = [(1280, 84), (1152, 76), (960, 70), (768, 64)];
const photoReadError =
    'Foto tidak dapat dibaca. Pilih foto lain atau lanjutkan tanpa foto.';

void checkReportPhotoLength(int size) {
  if (size > maxReportSourceBytes) {
    throw const FormatException(
        'Foto melebihi 10 MB. Pilih foto lain atau lanjutkan tanpa foto.');
  }
  if (size <= 0) throw const FormatException(photoReadError);
}

// Re-encode from the original rather than repeatedly compressing a previous
// pass. Keep the best usable result if a later pass fails.
Future<Uint8List> encodeReportPhoto(
    Future<Uint8List> Function(int edge, int quality) encode) async {
  Uint8List? best;
  for (final (edge, quality) in reportPhotoPresets) {
    try {
      final result = await encode(edge, quality);
      if (result.length < 4 ||
          result[0] != 0xff ||
          result[1] != 0xd8 ||
          result[2] != 0xff) {
        throw const FormatException(photoReadError);
      }
      if (best == null || result.length < best.length) best = result;
      if (best.length <= targetReportUploadBytes) break;
    } catch (_) {
      if (best != null && best.length <= maxReportUploadBytes) break;
    }
  }
  if (best == null || best.length > maxReportUploadBytes) {
    throw const FormatException(photoReadError);
  }
  return best;
}
