import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'gemini_engine.dart' show describeHttpError;
import 'transcription_engine.dart';

/// Any service that speaks the OpenAI `/audio/transcriptions` shape.
///
/// Tested presets: Groq (`whisper-large-v3-turbo`, ~$0.04/hour, very fast) and
/// OpenAI (`gpt-transcribe`, ~$0.27/hour).
///
/// The catch is the 25 MB upload limit, which most lecture files (30-70 MB)
/// blow past, so those files need the Gemini engine or a compressed copy.
class OpenAICompatibleEngine implements TranscriptionEngine {
  OpenAICompatibleEngine({
    required this.apiKey,
    required this.baseUrl,
    required this.model,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String apiKey;
  final String baseUrl;
  final String model;
  final http.Client _client;

  static const int maxUploadBytes = 24 * 1024 * 1024;

  @override
  String get id => 'openai';

  @override
  String get label => 'خدمة متوافقة مع OpenAI ($model)';

  @override
  String get priceNote => 'حوالي \$0.04 لكل ساعة على Groq، \$0.27 على OpenAI';

  @override
  Future<EngineResult> transcribe({
    required File audio,
    required String languageHint,
    void Function(EngineProgress progress)? onProgress,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const EngineException('مفتاح الخدمة مش موجود. ضيفه من الإعدادات.');
    }

    final size = await audio.length();
    if (size > maxUploadBytes) {
      final mb = (size / (1024 * 1024)).toStringAsFixed(1);
      throw EngineException(
        'الملف $mb ميجا، والخدمة دي بتقبل 25 ميجا كحد أقصى. '
        'استخدم محرك Gemini (بيقبل لحد 8 ساعات في الطلب الواحد) '
        'أو اضغط الملف قبل الرفع.',
      );
    }

    final endpoint = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/audio/transcriptions',
    );

    final request = http.MultipartRequest('POST', endpoint)
      ..headers['Authorization'] = 'Bearer $apiKey'
      ..fields['model'] = model
      ..fields['response_format'] = 'json';

    final language = iso639FromHint(languageHint);
    if (language != null) {
      if (model.startsWith('whisper')) {
        request.fields['language'] = language;
      } else {
        request.fields['languages[]'] = language;
      }
    }

    request.files.add(await http.MultipartFile.fromPath('file', audio.path));

    onProgress?.call(const EngineProgress('رفع الملف', null));

    final streamed = await _client.send(request);
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode != 200) {
      throw EngineException(describeHttpError(response));
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const EngineException('رد الخدمة مش مفهوم.');
    }
    final text = decoded is Map ? (decoded['text'] as String?)?.trim() : null;
    if (text == null || text.isEmpty) {
      throw const EngineException(
        'الخدمة رجّعت نص فاضي. يمكن الملف ما فيهوش كلام واضح.',
      );
    }
    return EngineResult(text);
  }
}

/// `ar-EG` -> `ar`, `auto` -> `null`.
String? iso639FromHint(String hint) {
  if (hint.isEmpty || hint == 'auto') return null;
  final primary = hint.split(RegExp('[-_]')).first.toLowerCase();
  if (primary.length != 2) return null;
  return primary;
}
