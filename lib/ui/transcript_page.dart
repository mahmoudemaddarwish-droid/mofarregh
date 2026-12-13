import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../data/transcript_store.dart';
import '../models/settings.dart';
import '../models/transcript.dart';
import '../services/audio_store.dart';
import '../services/engine_factory.dart';
import '../services/overlay_controller.dart';
import '../services/transcription_engine.dart';
import '../services/transcription_runner.dart';
import '../util/format.dart';

class TranscriptPage extends StatefulWidget {
  const TranscriptPage({
    super.key,
    required this.transcript,
    required this.settings,
    required this.store,
    required this.audioStore,
    this.overlay = const NoOverlayController(),
    this.engineBuilder,
  });

  final Transcript transcript;
  final AppSettings settings;
  final TranscriptStore store;
  final AudioStore audioStore;
  final OverlayController overlay;
  final EngineBuilder? engineBuilder;

  @override
  State<TranscriptPage> createState() => _TranscriptPageState();
}

class _TranscriptPageState extends State<TranscriptPage> {
  late Transcript _transcript = widget.transcript;
  EngineProgress? _progress;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // A fresh import arrives here already marked as running, so start it.
    // A job that previously failed waits for an explicit retry, because every
    // retry costs money.
    if (_transcript.status.isRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }

  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _progress = const EngineProgress('بدء التفريغ', 0);
    });

    // The floating card is the point of the share flow: the user is still in
    // WhatsApp, so show state there when the permission allows it.
    final overlayAvailable = await widget.overlay.canDraw();
    if (overlayAvailable) {
      await widget.overlay.show('جاري التفريغ…');
    }

    final engine = (widget.engineBuilder ?? buildEngine)(widget.settings);
    final runner = TranscriptionRunner(
      store: widget.store,
      engine: engine,
      audioExists: widget.audioStore.exists,
    );

    try {
      final updated = await runner.run(
        _transcript,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
          final percent = progress.fraction;
          widget.overlay.update(
            percent == null
                ? progress.stage
                : '${progress.stage} ${(percent * 100).round()}%',
          );
        },
      );
      if (!mounted) return;
      setState(() {
        _transcript = updated;
        _busy = false;
        _progress = null;
      });
      if (overlayAvailable) {
        await widget.overlay.update(updated.text);
      }
    } on EngineException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progress = null;
        _error = error.message;
      });
      if (overlayAvailable) {
        await widget.overlay.update('فشل: ${error.message}');
      }
    }
  }

  Future<void> _confirmRetry() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('إعادة التفريغ؟'),
        content: const Text(
          'هيرفع الملف تاني ويتحسب تكلفة تانية على حسابك في الخدمة.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('ابدأ'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _run();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _transcript.text));
    _showMessage('النص اتنسخ');
  }

  Future<void> _shareText() async {
    await SharePlus.instance.share(
      ShareParams(text: _transcript.text, subject: _transcript.title),
    );
  }

  Future<void> _shareFile() async {
    final directory = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}mofarregh',
    );
    await directory.create(recursive: true);
    final file = File(
      '${directory.path}${Platform.pathSeparator}${_transcript.title}.txt',
    );
    await file.writeAsString(_transcript.text, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/plain')],
        subject: _transcript.title,
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف التفريغ؟'),
        content: const Text('هيتحذف النص وملف الصوت من التطبيق.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('احذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await widget.store.delete(_transcript.id);
    final audioPath = _transcript.audioPath;
    if (audioPath != null) {
      await widget.audioStore.delete(audioPath);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showError = _error != null;
    final hasText = _transcript.hasText;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _transcript.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'حذف',
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            '${formatTimestamp(_transcript.createdAt)} · '
            '${formatBytes(_transcript.bytes)} · '
            '${languageLabel(_transcript.languageHint)}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (_busy) _ProgressCard(progress: _progress),
          if (showError)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.error_outline, color: theme.colorScheme.error),
                        const SizedBox(width: 8),
                        Text('التفريغ ما كملش', style: theme.textTheme.titleSmall),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SelectableText(_error!, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        onPressed: _busy ? null : _confirmRetry,
                        icon: const Icon(Icons.refresh),
                        label: const Text('جرّب تاني'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (hasText)
            SelectableText(
              _transcript.text,
              textDirection: looksArabic(_transcript.text)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.7),
            ),
          if (!_busy && !hasText && !showError)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text(
                'لسه مفيش نص.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ),
        ],
      ),
      bottomNavigationBar: hasText
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: _copy,
                        icon: const Icon(Icons.copy_all_outlined),
                        label: const Text('نسخ'),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: _shareText,
                        icon: const Icon(Icons.ios_share),
                        label: const Text('مشاركة'),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: _shareFile,
                        icon: const Icon(Icons.description_outlined),
                        label: const Text('ملف نصي'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.progress});

  final EngineProgress? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = progress?.fraction;
    final percent = value == null ? null : '${(value * 100).round()}%';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    progress?.stage ?? 'جاري التفريغ',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (percent != null) Text(percent, style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: value, minHeight: 8),
            ),
            const SizedBox(height: 10),
            Text(
              'سيب التطبيق مفتوح. التفريغ بيتم على سيرفر الخدمة، '
              'والملف ممكن ياخد من دقيقة لكذا دقيقة حسب طوله.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
