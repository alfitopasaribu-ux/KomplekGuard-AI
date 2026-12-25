import '../services/api_service.dart';
import 'push_stub.dart' if (dart.library.js_interop) 'push_web.dart';
export 'push_stub.dart' if (dart.library.js_interop) 'push_web.dart';

Future<Map<String, dynamic>> inbox([Map<String, dynamic>? body]) async {
  final response = await (body == null
      ? ApiService.get('/notifications')
      : ApiService.post('/notifications', body)).timeout(const Duration(seconds: 12));
  if (response['success'] != true) throw Exception('Notifikasi tidak tersedia');
  return Map<String, dynamic>.from(response['data'] as Map);
}

Future<void> disconnectPush() async {
  final result = await devicePush('off');
  if (result['error'] != null) throw Exception('Gagal memutus perangkat');
  if (result['endpoint'] != null) {
    await inbox({'op': 'unbind', 'endpoint': result['endpoint']});
  }
}
