import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'transcription_engine.dart';

/// Google Gemini Transcribe 1 (`gemini-transcribe-1`).
///
/// - Files up to 18 MB go inline in the request.
/// - Larger files go through the Files API with a resumable upload in 8 MiB
///   chunks, so a 70 MB lecture recording uploads with real progress.
/// - One request handles up to 8 hours of audio, so lecture files do not need
///   to be split.
///
/// Pricing (Google's list price, checked Dec 2026): about $0.0032 per audio
/// minute, roughly $0.19 per hour.
class GeminiEngine implements TranscriptionEngine {
  GeminiEngine({
    required this.apiKey,
    http.Client? client,
    this.model = 'gemini-transcribe-1',
    this.smartMode = false,
    this.inlineLimitBytes = defaultInlineLimitBytes,
  }) : _client = client ?? http.Client();

  final String apiKey;
  final String model;
  final bool smartMode;

  /// Files above this size take the Files API upload path. Overridable so
  /// tests can exercise both paths with tiny files.
  final int inlineLimitBytes;
  final http.Client _client;

  static const String _base = 'https://generativelanguage.googleapis.com';
  static const int defaultInlineLimitBytes = 18 * 1024 * 1024;
  static const int _chunkBytes = 8 * 1024 * 1024;

  @override
  String get id => 'gemini';

  @override
  String get label => 'Gemini Transcribe 1 (جوجل)';

  @override
  String get priceNote => 'حوالي \$0.19 لكل ساعة صوت';

  @override
  Future<EngineResult> transcribe({
    required File audio,
    required String languageHint,
    void Function(EngineProgress progress)? onProgress,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const EngineException(
        'مفتاح Gemini API مش موجود. ضيفه من شاشة الإعدادات الأول.',
      );
    }

    final size = await audio.length();
    if (size == 0) {
      throw const EngineException('الملف فاضي (صفر بايت).');
    }

    final mimeType = mimeTypeForPath(audio.path);
    onProgress?.call(const EngineProgress('تجهيز الملف', 0));

    final Map<String, dynamic> audioPart;
    if (size <= inlineLimitBytes) {
      final bytes = await audio.readAsBytes();
      audioPart = {
        'inlineData': {'mimeType': mimeType, 'data': base64Encode(bytes)},
      };
      onProgress?.call(const EngineProgress('رفع الملف', 1));
    } else {
      final fileUri = await _uploadFile(audio, mimeType, onProgress);
      audioPart = {
        'fileData': {'mimeType': mimeType, 'fileUri': fileUri},
      };
    }

    onProgress?.call(const EngineProgress('جاري التفريغ', null));

    final transcriptionConfig = <String, dynamic>{
      'mode': smartMode ? 'SMART' : 'VERBATIM',
      if (languageHint != 'auto') 'languageCodes': [languageHint],
    };

    final body = {
      'contents': [
        {
          'parts': [audioPart],
        },
      ],
      'generationConfig': {'audioTranscriptionConfig': transcriptionConfig},
    };

    final response = await _client.post(
      Uri.parse('$_base/v1beta/models/$model:generateContent'),
      headers: {
        'x-goog-api-key': apiKey,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body: jsonEncode(body),
    );

    if (response.statusCode != 200) {
      throw EngineException(describeHttpError(response));
    }

    return _parseResponse(utf8.decode(response.bodyBytes));
  }

  /// Resumable upload, as documented in Google's Files API quickstart.
  Future<String> _uploadFile(
    File audio,
    String mimeType,
    void Function(EngineProgress progress)? onProgress,
  ) async {
    final size = await audio.length();

    final start = await _client.post(
      Uri.parse('$_base/upload/v1beta/files'),
      headers: {
        'x-goog-api-key': apiKey,
        'X-Goog-Upload-Protocol': 'resumable',
        'X-Goog-Upload-Command': 'start',
        'X-Goog-Upload-Header-Content-Length': '$size',
        'X-Goog-Upload-Header-Content-Type': mimeType,
        'Content-Type': 'application/json; charset=utf-8',
      },
      body: jsonEncode({
        'file': {'display_name': p.basename(audio.path)},
      }),
    );

    if (start.statusCode != 200) {
      throw EngineException(describeHttpError(start));
    }

    final uploadUrl = start.headers['x-goog-upload-url'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw const EngineException(
        'السيرفر ما رجّعش رابط الرفع. جرّب تاني أو قلّل حجم الملف.',
      );
    }

    final handle = await audio.open();
    try {
      var offset = 0;
      while (offset < size) {
        final length = math.min(_chunkBytes, size - offset);
        await handle.setPosition(offset);
        final chunk = await handle.read(length);
        final isLast = offset + chunk.length >= size;

        final response = await _client.post(
          Uri.parse(uploadUrl),
          headers: {
            'X-Goog-Upload-Offset': '$offset',
            'X-Goog-Upload-Command': isLast ? 'upload, finalize' : 'upload',
          },
          body: chunk,
        );

        if (response.statusCode != 200) {
          throw EngineException(describeHttpError(response));
        }

        offset += chunk.length;
        onProgress?.call(EngineProgress('رفع الملف', offset / size));

        if (isLast) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          final file = decoded is Map && decoded['file'] is Map
              ? decoded['file'] as Map<String, dynamic>
              : decoded as Map<String, dynamic>;
          final uri = file['uri'] as String?;
          if (uri == null || uri.isEmpty) {
            throw const EngineException('الرفع خلص لكن مفيش رابط للملف.');
          }
          return uri;
        }
      }
    } finally {
      await handle.close();
    }

    throw const EngineException('الرفع ما كملش. جرّب تاني.');
  }

  EngineResult _parseResponse(String rawBody) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawBody);
    } on FormatException {
      throw const EngineException('رد السيرفر مش مفهوم.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const EngineException('رد السيرفر مش مفهوم.');
    }

    final buffer = StringBuffer();
    final candidates = decoded['candidates'];
    if (candidates is List) {
      for (final candidate in candidates) {
        if (candidate is! Map) continue;
        final content = candidate['content'];
        if (content is! Map) continue;
        final parts = content['parts'];
        if (parts is! List) continue;
        for (final part in parts) {
          if (part is! Map) continue;
          final transcription = part['audioTranscription'];
          final text = transcription is Map
              ? transcription['text'] as String?
              : part['text'] as String?;
          if (text == null || text.trim().isEmpty) continue;
          if (buffer.isNotEmpty) buffer.write(' ');
          buffer.write(text.trim());
        }
      }
    }

    final text = buffer.toString().trim();
    if (text.isEmpty) {
      final blockReason = decoded['promptFeedback'] is Map
          ? (decoded['promptFeedback'] as Map)['blockReason']
          : null;
      if (blockReason != null) {
        throw EngineException('الطلب اترفض: $blockReason');
      }
      throw const EngineException(
        'الخدمة رجّعت نص فاضي. يمكن الملف ما فيهوش كلام واضح.',
      );
    }
    return EngineResult(text);
  }
}

String describeHttpError(http.Response response) {
  var detail = '';
  try {
    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is Map) {
      final error = decoded['error'];
      if (error is Map && error['message'] is String) {
        detail = error['message'] as String;
      } else if (decoded['message'] is String) {
        detail = decoded['message'] as String;
      }
    }
  } on FormatException {
    detail = '';
  }

  final trimmed = detail.length > 300 ? '${detail.substring(0, 300)}…' : detail;
  final looksLikeKeyProblem = RegExp(
    r'api[\s_-]?key|permission|unauthori[sz]ed|invalid key|credential',
    caseSensitive: false,
  ).hasMatch(detail);

  final hint = switch (response.statusCode) {
    400 when looksLikeKeyProblem => ' (المفتاح مرفوض أو الصلاحية ناقصة)',
    400 => ' (طلب غير صحيح)',
    401 || 403 => ' (المفتاح مرفوض أو الصلاحية ناقصة)',
    413 => ' (الملف أكبر من المسموح)',
    429 => ' (تجاوزت حد الاستخدام، استنى شوية)',
    >= 500 => ' (مشكلة عند الخدمة نفسها، جرّب تاني بعد شوية)',
    _ => '',
  };
  return 'خطأ ${response.statusCode}$hint${trimmed.isEmpty ? '' : ': $trimmed'}';
}

String mimeTypeForPath(String path) {
  final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
  switch (ext) {
    case 'mp3':
    case 'mpga':
      return 'audio/mp3';
    case 'm4a':
      return 'audio/m4a';
    case 'wav':
      return 'audio/wav';
    case 'ogg':
    case 'opus':
      return 'audio/ogg';
    case 'flac':
      return 'audio/flac';
    case 'aac':
      return 'audio/aac';
    case 'aiff':
    case 'aif':
      return 'audio/aiff';
    case 'webm':
      return 'video/webm';
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mpeg':
    case 'mpg':
      return 'video/mpeg';
    default:
      return 'audio/mp3';
  }
}
