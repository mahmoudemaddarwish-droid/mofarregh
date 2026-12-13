import 'dart:io';

/// One progress tick. [fraction] is 0..1 when the engine can measure it,
/// `null` when the work is indeterminate (the transcription call itself).
class EngineProgress {
  const EngineProgress(this.stage, [this.fraction]);

  final String stage;
  final double? fraction;
}

class EngineResult {
  const EngineResult(this.text, {this.detectedLanguage});

  final String text;
  final String? detectedLanguage;
}

/// Anything the user can act on: missing key, file too big, service error.
class EngineException implements Exception {
  const EngineException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A speech-to-text backend.
abstract class TranscriptionEngine {
  String get id;
  String get label;

  /// Shown in the import sheet so the cost is never a surprise.
  String get priceNote;

  Future<EngineResult> transcribe({
    required File audio,
    required String languageHint,
    void Function(EngineProgress progress)? onProgress,
  });
}
