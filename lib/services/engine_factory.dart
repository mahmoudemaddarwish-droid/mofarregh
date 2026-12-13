import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/settings.dart';
import 'gemini_engine.dart';
import 'openai_compatible_engine.dart';
import 'transcription_engine.dart';

typedef EngineBuilder =
    TranscriptionEngine Function(AppSettings settings, {http.Client? client});

/// Builds the engine the user picked in settings.
///
/// The on-device option is deliberately not wired yet: it needs a whisper.cpp
/// Flutter plugin plus a ~575 MB model download, and on an Android CPU that
/// runs slower than real time (see README). Selecting it returns an engine that
/// explains that instead of pretending to work.
TranscriptionEngine buildEngine(
  AppSettings settings, {
  http.Client? client,
}) {
  switch (settings.engineId) {
    case EngineIds.openaiCompatible:
      return OpenAICompatibleEngine(
        apiKey: settings.openaiApiKey,
        baseUrl: settings.openaiBaseUrl,
        model: settings.openaiModel,
        client: client,
      );
    case EngineIds.onDevice:
      return const UnavailableOnDeviceEngine();
    case EngineIds.gemini:
    default:
      return GeminiEngine(
        apiKey: settings.geminiApiKey,
        smartMode: settings.smartMode,
        client: client,
      );
  }
}

class UnavailableOnDeviceEngine implements TranscriptionEngine {
  const UnavailableOnDeviceEngine();

  @override
  String get id => EngineIds.onDevice;

  @override
  String get label => 'على الجهاز (whisper.cpp)';

  @override
  String get priceNote => 'مجاني بعد تنزيل الموديل (~575 ميجا)';

  @override
  Future<EngineResult> transcribe({
    required File audio,
    required String languageHint,
    void Function(EngineProgress progress)? onProgress,
  }) async {
    throw const EngineException(
      'التفريغ على الجهاز لسه مش متفعّل في النسخة دي. '
      'محتاج بلوجن whisper.cpp وتنزيل موديل حوالي 575 ميجا، '
      'وعلى معالج موبايل عادي بيكوّن أبطأ من الوقت الحقيقي.',
    );
  }
}
