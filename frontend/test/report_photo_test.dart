// ignore_for_file: avoid_print

@TestOn('browser')
library;

import 'dart:typed_data';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:frontend/services/report_photo_limits.dart';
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

  test('10 MiB input becomes a small JPEG with no separate large source',
      () async {
    // Use a detailed synthetic photo. Padding sets an exact boundary without
    // relying on a particular browser's PNG compression implementation.
    final canvas = web.HTMLCanvasElement()
      ..width = 2048
      ..height = 1200;
    final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    final pixels = context.createImageData(2048.toJS, 1200);
    final bytes = pixels.data.toDart;
    var state = 11;
    for (var i = 0; i < bytes.length; i++) {
      state = (state * 16807) % 2147483647;
      bytes[i] = i % 4 == 3 ? 255 : state % 256;
    }
    context.putImageData(pixels, 0, 0);
    final png = base64Decode(canvas.toDataURL('image/png').split(',').last);
    expect(png.length, greaterThan(2000000));
    final source = Uint8List(10 * 1024 * 1024)
      ..setAll(0, png)
      ..setAll(png.length, utf8.encode('c2pa'));
    final file =
        XFile.fromData(source, name: 'large.png', mimeType: 'image/png');
    final result = await pickReportBytes(file);
    expect(result.bytes.sublist(0, 3), [255, 216, 255]);
    expect(result.bytes.length, lessThanOrEqualTo(targetReportUploadBytes));
    expect(result.credentialPhoto, isNull);
    final payload = jsonEncode(
        {'photoUrl': 'data:image/jpeg;base64,${base64Encode(result.bytes)}'});
    expect(payload.length, lessThan(600000));
    final image = web.HTMLImageElement()
      ..src = jsonDecode(payload)['photoUrl'] as String;
    await image.decode().toDart;
    expect(image.naturalWidth, lessThanOrEqualTo(1280));
    expect(image.naturalHeight, greaterThan(0));
    print(
        'Input ${source.length} bytes, JPEG ${result.bytes.length}, JSON ${payload.length}');
  });
  test('reject one byte above the limit before image decoding', () async {
    final file = XFile.fromData(Uint8List(10 * 1024 * 1024 + 1),
        name: 'large.jpg', mimeType: 'image/jpeg');
    await expectLater(
        pickReportBytes(file),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'message', contains('10 MB'))));
  });
  test('compression retries smaller and survives an encoder failure', () async {
    var attempts = 0;
    final result = await encodeReportPhoto((edge, quality) async {
      attempts++;
      if (attempts == 1) throw const FormatException();
      return Uint8List(attempts == 2 ? 2100000 : 310000)
        ..setAll(0, [255, 216, 255]);
    });
    expect(attempts, 3);
    expect(result.length, 310000);
  });
}
