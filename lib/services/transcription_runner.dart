import 'dart:io';

import '../data/transcript_store.dart';
import '../models/transcript.dart';
import 'transcription_engine.dart';

/// Runs one transcript job and keeps its stored status in step, so a job that
/// fails (bad key, no network, service error) is still visible in the list with
/// the reason instead of silently disappearing.
class TranscriptionRunner {
  TranscriptionRunner({
    required this.store,
    required this.engine,
    Future<bool> Function(String path)? audioExists,
  }) : audioExists = audioExists ?? _fileExists;

  static Future<bool> _fileExists(String path) => File(path).exists();

  final TranscriptStore store;
  final TranscriptionEngine engine;

  /// Whether the audio file is still on disk. Injectable so tests do not need
  /// real disk work inside the fake clock.
  final Future<bool> Function(String path) audioExists;

  Future<Transcript> run(
    Transcript transcript, {
    void Function(EngineProgress progress)? onProgress,
  }) async {
    final path = transcript.audioPath;
    if (path == null) {
      throw const EngineException('ملف الصوت الأصلي مش محفوظ، فمش ممكن نعيد التفريغ.');
    }
    final audio = File(path);
    if (!await audioExists(path)) {
      throw const EngineException('ملف الصوت مش موجود على الجهاز.');
    }

    var current = transcript.copyWith(
      status: TranscriptStatus.uploading,
      clearError: true,
      engineId: engine.id,
    );
    await store.save(current);

    try {
      final result = await engine.transcribe(
        audio: audio,
        languageHint: transcript.languageHint,
        onProgress: (progress) {
          current = current.copyWith(
            status: progress.fraction == null
                ? TranscriptStatus.transcribing
                : TranscriptStatus.uploading,
          );
          onProgress?.call(progress);
        },
      );

      final done = current.copyWith(
        status: TranscriptStatus.done,
        text: result.text,
        clearError: true,
      );
      await store.save(done);
      return done;
    } on EngineException catch (error) {
      await store.save(
        current.copyWith(status: TranscriptStatus.failed, error: error.message),
      );
      rethrow;
    } catch (error) {
      final message = 'خطأ غير متوقع: $error';
      await store.save(
        current.copyWith(status: TranscriptStatus.failed, error: message),
      );
      throw EngineException(message);
    }
  }
}
