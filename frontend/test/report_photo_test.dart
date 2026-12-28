@TestOn('browser')
library;

import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:frontend/services/report_photo.dart'
    if (dart.library.js_interop) 'package:frontend/services/report_photo_web.dart';

void main() {
  test(
      'PNG upload resized to JPEG, original only retained for credential marker',
      () async {
    final input = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    for (final hasMarker in [true, false]) {
      var original =
          Uint8List.fromList([...input, if (hasMarker) ...utf8.encode('c2pa')]);
      var file =
          XFile.fromData(original, name: 'test.png', mimeType: 'image/png');
      final value = await pickReportBytes(file);
      expect(value.bytes.sublist(0, 3), [255, 216, 255]);
      expect(value.credentialPhoto,
          hasMarker ? 'data:image/png;base64,${base64Encode(original)}' : null);
      expect(latin1.decode(value.bytes).contains('c2pa'), false);
    }
  });
}
