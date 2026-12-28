import 'api_service.dart';

class AiService {
  // The server reads the saved title, category, description and attachment.
  static Future<Map<String, dynamic>> fullAnalysis({
    required String alertId,
    bool analyzePhoto = false,
    String? credentialPhoto,
  }) {
    return ApiService.post('/ai/full-analysis', {
      'alertId': alertId,
      if (analyzePhoto) 'analyzePhoto': true,
      if (analyzePhoto && credentialPhoto != null)
        'credentialPhoto': credentialPhoto,
    }).timeout(const Duration(seconds: 28));
  }
}
