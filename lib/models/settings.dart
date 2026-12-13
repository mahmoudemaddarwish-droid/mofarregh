/// Engine identifiers used across the app.
class EngineIds {
  static const String gemini = 'gemini';
  static const String openaiCompatible = 'openai';
  static const String onDevice = 'ondevice';
}

/// User settings, persisted as JSON next to the transcripts.
///
/// API keys live in the app's private documents folder (not readable by other
/// apps on a normal device). Encrypting them with the Android Keystore is a
/// follow-up item, see README.
class AppSettings {
  const AppSettings({
    this.engineId = EngineIds.gemini,
    this.geminiApiKey = '',
    this.openaiApiKey = '',
    this.openaiBaseUrl = 'https://api.groq.com/openai/v1',
    this.openaiModel = 'whisper-large-v3-turbo',
    this.languageHint = 'auto',
    this.smartMode = false,
    this.setupDone = false,
  });

  final String engineId;
  final String geminiApiKey;
  final String openaiApiKey;
  final String openaiBaseUrl;
  final String openaiModel;

  /// `auto`, `ar-EG` or `en-US`.
  final String languageHint;

  /// Gemini Transcribe `SMART` mode (cleans fillers, adds formatting).
  /// Off means `VERBATIM`, which is what you want for lecture notes you will
  /// edit yourself.
  final bool smartMode;

  /// True once the first-run setup (key + the three permissions) has been
  /// shown, so the app never asks for it again.
  final bool setupDone;

  AppSettings copyWith({
    String? engineId,
    String? geminiApiKey,
    String? openaiApiKey,
    String? openaiBaseUrl,
    String? openaiModel,
    String? languageHint,
    bool? smartMode,
    bool? setupDone,
  }) {
    return AppSettings(
      engineId: engineId ?? this.engineId,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      openaiApiKey: openaiApiKey ?? this.openaiApiKey,
      openaiBaseUrl: openaiBaseUrl ?? this.openaiBaseUrl,
      openaiModel: openaiModel ?? this.openaiModel,
      languageHint: languageHint ?? this.languageHint,
      smartMode: smartMode ?? this.smartMode,
      setupDone: setupDone ?? this.setupDone,
    );
  }

  Map<String, dynamic> toJson() => {
    'engineId': engineId,
    'geminiApiKey': geminiApiKey,
    'openaiApiKey': openaiApiKey,
    'openaiBaseUrl': openaiBaseUrl,
    'openaiModel': openaiModel,
    'languageHint': languageHint,
    'smartMode': smartMode,
    'setupDone': setupDone,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      engineId: (json['engineId'] as String?) ?? EngineIds.gemini,
      geminiApiKey: (json['geminiApiKey'] as String?) ?? '',
      openaiApiKey: (json['openaiApiKey'] as String?) ?? '',
      openaiBaseUrl:
          (json['openaiBaseUrl'] as String?) ?? 'https://api.groq.com/openai/v1',
      openaiModel: (json['openaiModel'] as String?) ?? 'whisper-large-v3-turbo',
      languageHint: (json['languageHint'] as String?) ?? 'auto',
      smartMode: (json['smartMode'] as bool?) ?? false,
      setupDone: (json['setupDone'] as bool?) ?? false,
    );
  }

  bool get hasKeyForSelectedEngine {
    switch (engineId) {
      case EngineIds.gemini:
        return geminiApiKey.trim().isNotEmpty;
      case EngineIds.openaiCompatible:
        return openaiApiKey.trim().isNotEmpty;
      default:
        return false;
    }
  }
}
