import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mofarregh/app.dart';
import 'package:mofarregh/data/key_store.dart';
import 'package:mofarregh/data/settings_store.dart';
import 'package:mofarregh/data/transcript_store.dart';
import 'package:mofarregh/models/settings.dart';
import 'package:mofarregh/models/transcript.dart';
import 'package:mofarregh/services/audio_picker.dart';
import 'package:mofarregh/services/audio_store.dart';
import 'package:mofarregh/services/overlay_controller.dart';
import 'package:mofarregh/services/transcription_engine.dart';

class _FakePicker implements AudioPicker {
  _FakePicker(this.path);

  final String path;

  @override
  Future<PickedAudio?> pick() async =>
      PickedAudio(path: path, name: 'lecture.mp3', bytes: 2048);
}

/// Keeps the test free of real disk work, which a widget test's fake clock
/// cannot drive.
class _FakeAudioStore implements AudioStore {
  final Map<String, String> saved = {};

  @override
  Future<String> save(PickedAudio picked, String id, {String? extension}) async {
    final path = '/fake/audio/$id.mp3';
    saved[path] = picked.path;
    return path;
  }

  @override
  Future<bool> exists(String path) async => saved.containsKey(path);

  @override
  Future<void> delete(String path) async => saved.remove(path);
}

class _FakeOverlay implements OverlayController {
  final List<String> messages = [];
  final List<String> workerKeys = [];
  bool shown = false;
  bool hidden = false;

  @override
  Future<bool> canDraw() async => true;

  @override
  Future<void> requestPermission() async {}

  @override
  Future<bool> canPostNotifications() async => true;

  @override
  Future<void> requestNotifications() async {}

  @override
  Future<bool> isIgnoringBattery() async => true;

  @override
  Future<void> requestBatteryExemption() async {}

  @override
  Future<bool> show(String text) async {
    shown = true;
    messages.add(text);
    return true;
  }

  @override
  Future<void> update(String text) async => messages.add(text);

  @override
  Future<void> hide() async => hidden = true;

  @override
  Future<void> setDataRoot(String path) async {}

  @override
  Future<void> storeWorkerKey(String key) async => workerKeys.add(key);
}

class _FakeEngine implements TranscriptionEngine {
  int calls = 0;

  @override
  String get id => EngineIds.gemini;

  @override
  String get label => 'محرك تجريبي';

  @override
  String get priceNote => 'مجاني في الاختبار';

  @override
  Future<EngineResult> transcribe({
    required File audio,
    required String languageHint,
    void Function(EngineProgress progress)? onProgress,
  }) async {
    calls++;
    onProgress?.call(const EngineProgress('رفع الملف', 0.5));
    onProgress?.call(const EngineProgress('جاري التفريغ'));
    return const EngineResult('ده نص تجريبي للمحاضرة');
  }
}

class _FailingEngine implements TranscriptionEngine {
  @override
  String get id => EngineIds.gemini;

  @override
  String get label => 'محرك بيفشل';

  @override
  String get priceNote => '—';

  @override
  Future<EngineResult> transcribe({
    required File audio,
    required String languageHint,
    void Function(EngineProgress progress)? onProgress,
  }) async {
    throw const EngineException('المفتاح مرفوض أو الصلاحية ناقصة');
  }
}

/// Pumps fixed frames instead of `pumpAndSettle`, because the app shows
/// indeterminate spinners that would never settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late InMemoryTranscriptStore transcripts;
  late _FakeEngine engine;
  late _FakeAudioStore audioStore;
  late InMemoryKeyStore keyStore;

  setUp(() {
    transcripts = InMemoryTranscriptStore();
    engine = _FakeEngine();
    audioStore = _FakeAudioStore();
    keyStore = InMemoryKeyStore();
  });

  Future<void> pumpApp(
    WidgetTester tester,
    AppSettings settings, {
    TranscriptionEngine? customEngine,
    Future<int> Function(String key)? keyValidator,
    OverlayController? overlay,
  }) async {
    keyStore = InMemoryKeyStore(
      gemini: settings.geminiApiKey,
      openAi: settings.openaiApiKey,
    );
    await tester.pumpWidget(
      MofarreghApp(
        transcripts: transcripts,
        settingsStore: InMemorySettingsStore(settings.copyWith(setupDone: true)),
        audioPicker: _FakePicker('/picked/lecture.mp3'),
        audioStore: audioStore,
        keyStore: keyStore,
        keyValidator: keyValidator,
        overlay: overlay ?? const NoOverlayController(),
        engineBuilder: (settings, {client}) => customEngine ?? engine,
      ),
    );
    await _settle(tester);
  }

  Future<void> openImportSheet(WidgetTester tester) async {
    await tester.tap(find.text('تفريغ جديد'));
    await tester.pumpAndSettle();
  }

  Future<void> pickFile(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'اختيار ملف صوتي'));
    await _settle(tester);
  }

  testWidgets('empty state shows before anything is imported', (tester) async {
    await pumpApp(tester, const AppSettings(geminiApiKey: 'test-key'));

    expect(find.text('مفيش تفريغات لسه'), findsOneWidget);
    expect(find.text('تفريغ جديد'), findsOneWidget);
  });

  testWidgets('importing a file runs the engine and keeps the text', (
    tester,
  ) async {
    await pumpApp(tester, const AppSettings(geminiApiKey: 'test-key'));

    await openImportSheet(tester);
    expect(find.text('تفريغ ملف جديد'), findsOneWidget);

    await pickFile(tester);

    expect(engine.calls, 1);

    final saved = await transcripts.list();
    expect(saved, hasLength(1));
    expect(saved.single.status, TranscriptStatus.done);
    expect(saved.single.text, 'ده نص تجريبي للمحاضرة');
    expect(saved.single.title, 'lecture');
    expect(saved.single.languageHint, 'auto');
    expect(audioStore.saved.containsKey(saved.single.audioPath), isTrue);
    expect(find.byType(SelectableText), findsWidgets);
  });

  testWidgets('the language chip is passed to the engine', (tester) async {
    await pumpApp(tester, const AppSettings(geminiApiKey: 'test-key'));

    await openImportSheet(tester);
    await tester.tap(find.text('عربي (مصر)'));
    await _settle(tester);
    await pickFile(tester);

    final saved = await transcripts.list();
    expect(saved.single.languageHint, 'ar-EG');
  });

  testWidgets('first run asks for the key before anything else', (
    tester,
  ) async {
    await pumpApp(tester, const AppSettings());

    expect(find.textContaining('إعداد أول مرة'), findsOneWidget);
    expect(find.text('مفيش تفريغات لسه'), findsNothing);
    expect(find.text('تفريغ جديد'), findsNothing);
  });

  testWidgets('a valid key is saved and unlocks the app', (tester) async {
    await pumpApp(
      tester,
      const AppSettings(),
      keyValidator: (key) async => 70,
    );

    expect(find.textContaining('إعداد أول مرة'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'AIza-test-key');
    await tester.ensureVisible(find.text('تحقق واحفظ'));
    await _settle(tester);
    await tester.tap(find.text('تحقق واحفظ'));
    await _settle(tester);

    // The one-time permission setup follows the key; a real user dismisses it
    // the same way before landing on the list.
    final finishSetup = find.text('تمام، كمّل');
    if (finishSetup.evaluate().isNotEmpty) {
      await tester.tap(finishSetup);
      await _settle(tester);
    }

    expect(await keyStore.readGeminiKey(), 'AIza-test-key');
    expect(find.text('مفيش تفريغات لسه'), findsOneWidget);
  });

  testWidgets('a failed engine shows the reason and offers a retry', (
    tester,
  ) async {
    await pumpApp(
      tester,
      const AppSettings(geminiApiKey: 'test-key'),
      customEngine: _FailingEngine(),
    );

    await openImportSheet(tester);
    await pickFile(tester);

    expect(find.text('التفريغ ما كملش'), findsOneWidget);
    expect(find.textContaining('المفتاح مرفوض'), findsWidgets);

    final saved = await transcripts.list();
    expect(saved.single.status, TranscriptStatus.failed);
    expect(saved.single.error, contains('المفتاح مرفوض'));
  });

  testWidgets('a key saved before this version is handed to the service on launch', (
    tester,
  ) async {
    // The share service cannot read secure storage, so an install that already
    // had a key (from an older version) must sync it the first time the app
    // opens rather than only when the user saves it again.
    final overlay = _FakeOverlay();
    await pumpApp(
      tester,
      const AppSettings(geminiApiKey: 'key-from-an-older-install'),
      overlay: overlay,
    );

    expect(overlay.workerKeys, ['key-from-an-older-install']);
  });

  testWidgets('the floating card follows the transcription', (tester) async {
    final overlay = _FakeOverlay();
    await pumpApp(
      tester,
      const AppSettings(geminiApiKey: 'test-key'),
      overlay: overlay,
    );

    await openImportSheet(tester);
    await pickFile(tester);

    expect(overlay.shown, isTrue);
    expect(overlay.messages.first, contains('جاري التفريغ'));
    expect(overlay.messages.last, 'ده نص تجريبي للمحاضرة');
  });

  testWidgets('an existing transcript opens from the list', (tester) async {
    await transcripts.save(
      Transcript(
        id: 'old',
        title: 'محاضرة قديمة',
        sourceName: 'old.mp3',
        bytes: 1024,
        createdAt: DateTime(2026, 12, 10, 9, 30),
        languageHint: 'ar-EG',
        engineId: EngineIds.gemini,
        status: TranscriptStatus.done,
        text: 'نص محفوظ من قبل',
      ),
    );

    await pumpApp(tester, const AppSettings(geminiApiKey: 'test-key'));

    expect(find.text('محاضرة قديمة'), findsOneWidget);

    await tester.tap(find.text('محاضرة قديمة'));
    await _settle(tester);

    expect(find.byType(SelectableText), findsWidgets);
    expect(engine.calls, 0, reason: 'a finished transcript must not re-run');
  });
}
