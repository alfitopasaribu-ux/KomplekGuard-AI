import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';

Future<({Uint8List bytes, String? credentialPhoto})> pickReportBytes(
        XFile file) async =>
    (bytes: await file.readAsBytes(), credentialPhoto: null);
