/// A single transcription job plus its result.
///
/// Stored as one JSON file per transcript in the app's private documents
/// directory, so the list survives app restarts without a database plugin.
enum TranscriptStatus { queued, uploading, transcribing, done, failed }

extension TranscriptStatusLabels on TranscriptStatus {
  String get label {
    switch (this) {
      case TranscriptStatus.queued:
        return 'في الانتظار';
      case TranscriptStatus.uploading:
        return 'جاري الرفع';
      case TranscriptStatus.transcribing:
        return 'جاري التفريغ';
      case TranscriptStatus.done:
        return 'تم';
      case TranscriptStatus.failed:
        return 'فشل';
    }
  }

  bool get isRunning =>
      this == TranscriptStatus.queued ||
      this == TranscriptStatus.uploading ||
      this == TranscriptStatus.transcribing;
}

class Transcript {
  const Transcript({
    required this.id,
    required this.title,
    required this.sourceName,
    required this.bytes,
    required this.createdAt,
    required this.languageHint,
    required this.engineId,
    required this.status,
    this.text = '',
    this.error,
    this.audioPath,
  });

  final String id;
  final String title;

  /// Original file name as picked by the user.
  final String sourceName;
  final int bytes;
  final DateTime createdAt;

  /// BCP-47 code such as `ar-EG`, or `auto` for language detection.
  final String languageHint;

  /// Which engine produced (or will produce) the text.
  final String engineId;
  final TranscriptStatus status;
  final String text;
  final String? error;

  /// Local copy of the audio file, kept so the job can be retried.
  final String? audioPath;

  bool get hasText => text.trim().isNotEmpty;

  Transcript copyWith({
    String? title,
    TranscriptStatus? status,
    String? text,
    String? error,
    bool clearError = false,
    String? audioPath,
    String? engineId,
    String? languageHint,
  }) {
    return Transcript(
      id: id,
      title: title ?? this.title,
      sourceName: sourceName,
      bytes: bytes,
      createdAt: createdAt,
      languageHint: languageHint ?? this.languageHint,
      engineId: engineId ?? this.engineId,
      status: status ?? this.status,
      text: text ?? this.text,
      error: clearError ? null : (error ?? this.error),
      audioPath: audioPath ?? this.audioPath,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'sourceName': sourceName,
    'bytes': bytes,
    'createdAt': createdAt.toIso8601String(),
    'languageHint': languageHint,
    'engineId': engineId,
    'status': status.name,
    'text': text,
    if (error != null) 'error': error,
    if (audioPath != null) 'audioPath': audioPath,
  };

  factory Transcript.fromJson(Map<String, dynamic> json) {
    return Transcript(
      id: json['id'] as String,
      title: (json['title'] as String?) ?? 'بدون عنوان',
      sourceName: (json['sourceName'] as String?) ?? '',
      bytes: (json['bytes'] as num?)?.toInt() ?? 0,
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      languageHint: (json['languageHint'] as String?) ?? 'auto',
      engineId: (json['engineId'] as String?) ?? 'gemini',
      status: TranscriptStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => TranscriptStatus.done,
      ),
      text: (json['text'] as String?) ?? '',
      error: json['error'] as String?,
      audioPath: json['audioPath'] as String?,
    );
  }
}
