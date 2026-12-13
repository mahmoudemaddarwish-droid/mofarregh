import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data/key_store.dart';
import 'data/settings_store.dart';
import 'data/transcript_store.dart';
import 'models/transcript.dart';
import 'services/audio_picker.dart';
import 'services/audio_store.dart';
import 'services/engine_factory.dart';
import 'services/transcription_engine.dart';
import 'services/transcription_runner.dart';
import 'util/audio_format.dart';
import 'util/format.dart';

/// The channel the transcription service talks to this isolate on.
const MethodChannel workerChannel = MethodChannel('mofarregh/worker');

/// Entry point of the headless engine behind the share flow.
///
/// Sharing a voice note from WhatsApp must not open the app: the share activity
/// copies the file, starts the service, and closes. The service boots this
/// isolate, which does the upload and the transcription and reports progress
/// back so the floating card can follow along. Nothing here touches the UI.
@pragma('vm:entry-point')
Future<void> shareWorkerMain() async {
  WidgetsFlutterBinding.ensureInitialized();

  workerChannel.setMethodCallHandler((call) async {
    if (call.method != 'transcribe') return null;
    final raw = call.arguments;
    final args = raw is Map ? raw : const {};
    final path = args['path'] as String? ?? '';
    final name = args['name'] as String? ?? 'shared-audio';
    return transcribeSharedAudio(path: path, name: name);
  });

  // The service waits for this before sending the first job, so the handler is
  // always installed before a call can arrive.
  await workerChannel.invokeMethod<void>('ready');
}

/// Runs one shared file end to end and returns what the card should show:
/// `{'text': ...}` on success, `{'error': ...}` when something stopped it.
///
/// The transcript is saved before anything is uploaded, so a failed run is
/// still in the list with its reason and can be retried from inside the app.
Future<Map<String, Object?>> transcribeSharedAudio({
  required String path,
  required String name,
  KeyStore? keyStore,
  EngineBuilder? engineBuilder,
  Directory? documentsDirectory,
}) async {
  if (path.isEmpty || !await File(path).exists()) {
    return {'error': 'ملف الصوت مش موجود على الجهاز'};
  }

  final documents =
      documentsDirectory ?? await getApplicationDocumentsDirectory();
  final root = Directory(p.join(documents.path, 'mofarregh'));
  final transcripts = JsonTranscriptStore(
    Directory(p.join(root.path, 'transcripts')),
  );
  final settingsStore = JsonSettingsStore(
    File(p.join(root.path, 'settings.json')),
  );
  final audioStore = FileAudioStore(Directory(p.join(root.path, 'audio')));
  final keys = keyStore ?? SecureKeyStore();

  final stored = await settingsStore.load();
  final settings = stored.copyWith(
    geminiApiKey: await keys.readGeminiKey(),
    openaiApiKey: await keys.readOpenAiKey(),
  );

  if (!settings.hasKeyForSelectedEngine) {
    return {'error': 'محتاج مفتاح API — افتح مُفرِّغ وضيفه من الإعدادات'};
  }

  final id = newId();
  // WhatsApp voice notes arrive as audio/ogg, sometimes with no extension at
  // all, so the real format comes from the file header.
  final extension = await resolveAudioExtension(path, name);
  final bytes = await File(path).length();
  final picked = PickedAudio(path: path, name: name, bytes: bytes);

  final String audioPath;
  try {
    audioPath = await audioStore.save(picked, id, extension: extension);
  } on FileSystemException catch (error) {
    return {'error': 'مش قادر أحفظ نسخة من الملف: ${error.message}'};
  }

  final transcript = Transcript(
    id: id,
    title: p.basenameWithoutExtension(name),
    sourceName: name,
    bytes: bytes,
    createdAt: DateTime.now(),
    languageHint: settings.languageHint,
    engineId: settings.engineId,
    status: TranscriptStatus.uploading,
    audioPath: audioPath,
  );
  await transcripts.save(transcript);

  final runner = TranscriptionRunner(
    store: transcripts,
    engine: (engineBuilder ?? buildEngine)(settings),
    audioExists: audioStore.exists,
  );

  try {
    final done = await runner.run(
      transcript,
      onProgress: (progress) {
        final percent = progress.fraction;
        unawaited(
          _report(
            percent == null
                ? progress.stage
                : '${progress.stage} ${(percent * 100).round()}%',
          ),
        );
      },
    );
    if (!done.hasText) {
      return {'error': 'النص رجع فاضي — جرّب تاني من التطبيق'};
    }
    return {'text': done.text};
  } on EngineException catch (error) {
    return {'error': 'فشل: ${error.message}'};
  }
}

/// Best-effort progress for the floating card. A missing card must never break
/// the run: the transcript on disk is the real result.
Future<void> _report(String text) async {
  try {
    await workerChannel.invokeMethod<void>('progress', {'text': text});
  } on MissingPluginException {
    // No service attached.
  } on PlatformException {
    // Ignore.
  }
}
