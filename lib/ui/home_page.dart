import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../data/key_store.dart';
import '../data/settings_store.dart';
import '../data/transcript_store.dart';
import '../models/settings.dart';
import '../models/transcript.dart';
import '../services/audio_picker.dart';
import '../services/audio_store.dart';
import '../services/engine_factory.dart';
import '../services/overlay_controller.dart';
import '../services/share_source.dart';
import '../services/transcription_engine.dart';
import '../util/audio_format.dart';
import '../util/format.dart';
import 'onboarding_page.dart';
import 'permission_setup_page.dart';
import 'settings_page.dart';
import 'transcript_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.transcripts,
    required this.settingsStore,
    required this.audioPicker,
    required this.audioStore,
    required this.keyStore,
    this.shareSource = const NoShareSource(),
    this.keyValidator,
    this.overlay = const NoOverlayController(),
    this.engineBuilder,
  });

  final TranscriptStore transcripts;
  final SettingsStore settingsStore;
  final AudioPicker audioPicker;
  final AudioStore audioStore;
  final KeyStore keyStore;
  final ShareSource shareSource;
  final Future<int> Function(String key)? keyValidator;
  final OverlayController overlay;
  final EngineBuilder? engineBuilder;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Transcript> _items = const [];
  AppSettings _settings = const AppSettings();
  bool _loading = true;
  bool _needsOnboarding = false;
  bool _overlayReady = true;

  TranscriptionEngine get _engine =>
      (widget.engineBuilder ?? buildEngine)(_settings);

  @override
  void initState() {
    super.initState();
    _boot();
  }

  /// Settings must be loaded before anything asks for a key or an engine, so a
  /// share that launches the app cannot land on a disabled confirm sheet.
  Future<void> _boot() async {
    await _load();
    await _listenForShares();
  }

  Future<void> _load() async {
    final stored = await widget.settingsStore.load();
    final geminiKey = await widget.keyStore.readGeminiKey();
    final openAiKey = await widget.keyStore.readOpenAiKey();
    final settings = stored.copyWith(
      geminiApiKey: geminiKey,
      openaiApiKey: openAiKey,
    );
    final items = await widget.transcripts.list();
    final overlayReady = await widget.overlay.canDraw();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _items = items;
      _loading = false;
      _needsOnboarding = geminiKey.trim().isEmpty;
      _overlayReady = overlayReady;
    });
  }

  Future<void> _completeOnboarding(String key) async {
    await widget.keyStore.writeGeminiKey(key);
    if (!mounted) return;
    setState(() {
      _settings = _settings.copyWith(
        geminiApiKey: key,
        engineId: EngineIds.gemini,
      );
      _needsOnboarding = false;
    });
  }

  /// Audio shared from WhatsApp or another app: confirm quickly (every run
  /// costs money), then import it the same way as a picked file.
  Future<void> _listenForShares() async {
    final initial = await widget.shareSource.initialShare();
    for (final audio in initial) {
      await _confirmShared(audio);
    }
    widget.shareSource.shares().listen(_confirmShared);
  }

  Future<void> _confirmShared(PickedAudio audio) async {
    if (!mounted) return;
    final language = await _askForLanguage(
      title: 'تفريغ الملف المشترك',
      subtitle: audio.name,
    );
    if (language == null || !mounted) return;

    // First share: ask for the floating-card permissions right away, then keep
    // going without sending the user back to the list.
    if (!await widget.overlay.canDraw()) {
      if (!mounted) return;
      await showPermissionSetup(context, widget.overlay);
      if (!mounted) return;
      final ready = await widget.overlay.canDraw();
      if (!mounted) return;
      setState(() => _overlayReady = ready);
    }

    await _importPicked(audio, language);
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<AppSettings>(
      MaterialPageRoute(
        builder: (_) =>
            SettingsPage(
          settings: _settings,
          store: widget.settingsStore,
          overlay: widget.overlay,
        ),
      ),
    );
    if (updated != null) {
      await widget.settingsStore.save(updated);
      await widget.keyStore.writeGeminiKey(updated.geminiApiKey);
      await widget.keyStore.writeOpenAiKey(updated.openaiApiKey);
      if (!mounted) return;
      setState(() {
        _settings = updated;
        _needsOnboarding = updated.geminiApiKey.trim().isEmpty;
      });
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _startNewTranscription() async {
    final language = await _askForLanguage();
    if (language == null || !mounted) return;

    PickedAudio? picked;
    try {
      picked = await widget.audioPicker.pick();
    } on EngineException catch (error) {
      _showMessage(error.message);
      return;
    }
    if (picked == null) return;
    await _importPicked(picked, language);
  }

  Future<String?> _askForLanguage({String title = 'تفريغ ملف جديد', String? subtitle}) {
    var language = _settings.languageHint;
    final engine = _engine;
    final needsKey = !_settings.hasKeyForSelectedEngine;

    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) => Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 4,
              bottom: 20 + MediaQuery.of(sheetContext).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: theme.textTheme.titleLarge),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.cloud_outlined, size: 18, color: theme.colorScheme.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                engine.label,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          engine.priceNote,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('لغة التسجيل', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final option in _languageOptions)
                      ChoiceChip(
                        label: Text(option.label),
                        selected: language == option.value,
                        onSelected: (_) =>
                            setSheetState(() => language = option.value),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: needsKey
                      ? null
                      : () => Navigator.of(sheetContext).pop(language),
                  icon: Icon(
                    subtitle == null
                        ? Icons.folder_open_outlined
                        : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    subtitle == null ? 'اختيار ملف صوتي' : 'ابدأ التفريغ',
                  ),
                ),
                if (needsKey) ...[
                  const SizedBox(height: 10),
                  Text(
                    'محتاج تضيف مفتاح API للإعدادات الأول.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      _openSettings();
                    },
                    child: const Text('افتح الإعدادات'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _importPicked(PickedAudio picked, String languageHint) async {
    final id = newId();
    // WhatsApp voice notes often arrive without a usable extension, so the real
    // format is read from the file header before choosing the engine mime type.
    final extension = await resolveAudioExtension(picked.path, picked.name);

    final String audioPath;
    try {
      audioPath = await widget.audioStore.save(picked, id, extension: extension);
    } on FileSystemException catch (error) {
      _showMessage('مش قادر أحفظ نسخة من الملف: ${error.message}');
      return;
    }

    final transcript = Transcript(
      id: id,
      title: p.basenameWithoutExtension(picked.name),
      sourceName: picked.name,
      bytes: picked.bytes,
      createdAt: DateTime.now(),
      languageHint: languageHint,
      engineId: _settings.engineId,
      status: TranscriptStatus.uploading,
      audioPath: audioPath,
    );
    await widget.transcripts.save(transcript);
    if (!mounted) return;
    setState(() => _items = [transcript, ..._items]);
    await _openTranscript(transcript);
  }

  Future<void> _openTranscript(Transcript transcript) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TranscriptPage(
          transcript: transcript,
          settings: _settings,
          store: widget.transcripts,
          audioStore: widget.audioStore,
          overlay: widget.overlay,
          engineBuilder: widget.engineBuilder,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('مُفرِّغ'),
        actions: [
          IconButton(
            tooltip: 'الإعدادات',
            onPressed: _openSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      // No importing until the user's own key is in place.
      floatingActionButton: _loading || _needsOnboarding
          ? null
          : FloatingActionButton.extended(
              onPressed: _startNewTranscription,
              icon: const Icon(Icons.add),
              label: const Text('تفريغ جديد'),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _needsOnboarding
          ? OnboardingPage(
              onSubmit: _completeOnboarding,
              validator: widget.keyValidator,
            )
          : _items.isEmpty
          ? _EmptyState(onPick: _startNewTranscription)
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              itemCount: _items.length + (_overlayReady ? 0 : 1),
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                if (!_overlayReady && index == 0) {
                  return _OverlayBanner(
                    onEnable: () async {
                      await showPermissionSetup(context, widget.overlay);
                      if (!mounted) return;
                      final ready = await widget.overlay.canDraw();
                      if (!mounted) return;
                      setState(() => _overlayReady = ready);
                    },
                  );
                }
                final item = _items[index - (_overlayReady ? 0 : 1)];
                return Card(
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: _StatusIcon(status: item.status),
                    title: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${formatTimestamp(item.createdAt)} · ${formatBytes(item.bytes)}'
                      ' · ${item.status.label}',
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => _openTranscript(item),
                  ),
                );
              },
            ),
    );
  }
}

class _OverlayBanner extends StatelessWidget {
  const _OverlayBanner({required this.onEnable});

  final VoidCallback onEnable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(Icons.picture_in_picture_alt_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'فعّل الطبقة العائمة عشان تشوف النص فوق واتساب.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextButton(onPressed: onEnable, child: const Text('فعّل')),
          ],
        ),
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status});

  final TranscriptStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (status) {
      case TranscriptStatus.done:
        return Icon(Icons.check_circle, color: scheme.primary);
      case TranscriptStatus.failed:
        return Icon(Icons.error_outline, color: scheme.error);
      case TranscriptStatus.queued:
      case TranscriptStatus.uploading:
      case TranscriptStatus.transcribing:
        return SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            color: scheme.primary,
          ),
        );
    }
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onPick});

  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.graphic_eq,
              size: 56,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text('مفيش تفريغات لسه', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'اختار تسجيل محاضرة، أو اعمل share لرسالة صوتية من واتساب على التطبيق.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: onPick,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('اختار ملف صوتي'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageOption {
  const _LanguageOption(this.value, this.label);

  final String value;
  final String label;
}

const _languageOptions = [
  _LanguageOption('auto', 'تلقائي'),
  _LanguageOption('ar-EG', 'عربي (مصر)'),
  _LanguageOption('en-US', 'إنجليزي'),
];
