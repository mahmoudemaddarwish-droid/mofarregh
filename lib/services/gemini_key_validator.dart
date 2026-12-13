import 'dart:convert';

import 'package:http/http.dart' as http;

import 'transcription_engine.dart';

/// The lightest possible check that a Gemini API key works: list the models the
/// key can see. It costs nothing (no audio tokens) and returns in a second.
///
/// Returns the number of models the key can reach, which is enough to show the
/// user something concrete.
Future<int> validateGeminiKey(
  String apiKey, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final trimmed = apiKey.trim();
  if (trimmed.isEmpty) {
    throw const EngineException('لصق المفتاح الأول.');
  }

  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .get(
          Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models?pageSize=200',
          ),
          headers: {'x-goog-api-key': trimmed},
        )
        .timeout(timeout);

    if (response.statusCode != 200) {
      var detail = '';
      try {
        final decoded = jsonDecode(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
        if (decoded is Map && decoded['error'] is Map) {
          final message = (decoded['error'] as Map)['message'];
          if (message is String) detail = message;
        }
      } on FormatException {
        detail = '';
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403) {
        throw EngineException(
          'المفتاح مش مقبول${detail.isEmpty ? '' : ': $detail'}',
        );
      }
      throw EngineException('الخدمة ردّت بخطأ ${response.statusCode}.');
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) {
      throw const EngineException('رد غير مفهوم من الخدمة.');
    }
    final models = decoded['models'];
    final count = models is List ? models.length : 0;
    if (count == 0) {
      throw const EngineException(
        'المفتاح اشتغل بس مش شايف أي موديل. جرّب مفتاح تاني.',
      );
    }
    return count;
  } on EngineException {
    rethrow;
  } catch (error) {
    throw EngineException('مش قادر أوصل للخدمة: $error');
  } finally {
    if (client == null) httpClient.close();
  }
}
