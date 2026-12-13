import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/gemini_key_validator.dart';
import '../services/transcription_engine.dart';

/// First-run setup: the app cannot transcribe anything until the user puts in
/// their own API key, so this screen explains how to get one for free and
/// checks it before saving.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onSubmit, this.validator});

  /// Saves the key (secure storage) and flips the app into its normal state.
  final Future<void> Function(String key) onSubmit;

  /// Returns how many models the key can see; throws [EngineException] when the
  /// key is rejected. Injectable for tests.
  final Future<int> Function(String key)? validator;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final TextEditingController _controller = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  int? _modelCount;

  static final Uri _studioUrl = Uri.parse(
    'https://aistudio.google.com/apikey',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openStudio() async {
    final opened = await launchUrl(
      _studioUrl,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      setState(() {
        _error = 'مش قادر أفتح المتصفح. افتح الرابط ده بنفسك: $_studioUrl';
      });
    }
  }

  Future<void> _submit() async {
    final key = _controller.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'لصق المفتاح الأول.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _modelCount = null;
    });

    try {
      final validator = widget.validator ?? validateGeminiKey;
      final count = await validator(key);
      await widget.onSubmit(key);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _modelCount = count;
      });
    } on EngineException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'حصل خطأ: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('إعداد أول مرة — خطوة ١ من ٢: المفتاح')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          Text(
            'التطبيق بيرفع التسجيل على خدمة تفريغ، ومحتاج مفتاحك انت.',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'المفتاح بيتخزن مشفّر على جهازك، ومحدش غيرك بيشوفه.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          _Step(
            number: '١',
            title: 'افتح Google AI Studio',
            body: 'من المتصفح، وسجّل دخول بحساب جوجل بتاعك.',
            action: FilledButton.tonalIcon(
              onPressed: _openStudio,
              icon: const Icon(Icons.open_in_new),
              label: const Text('افتح aistudio.google.com/apikey'),
            ),
          ),
          const SizedBox(height: 12),
          const _Step(
            number: '٢',
            title: 'اعمل مفتاح جديد',
            body:
                'اضغط "Create API key" واختار المشروع، وبعدها انسخ المفتاح '
                '(بيبدأ بـ AIza). التفريغ بيتحاسب بالدقيقة، ومحاضرة ساعة '
                'بتكلّف حوالي 20 سنت.',
          ),
          const SizedBox(height: 12),
          const _Step(
            number: '٣',
            title: 'الصق المفتاح هنا',
            body: 'هنختبره على طول قبل ما نحفظه.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'مفتاح Gemini API',
              hintText: 'AIza…',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _obscure ? 'إظهار' : 'إخفاء',
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                ),
              ),
            ),
            onSubmitted: (_) => _busy ? null : _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          if (_modelCount != null) ...[
            const SizedBox(height: 10),
            Text(
              'المفتاح شغال — شايف $_modelCount موديل. تمام.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: Text(_busy ? 'بنتحقق…' : 'تحقق واحفظ'),
          ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.body,
    this.action,
  });

  final String number;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Text(
                    number,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: theme.textTheme.bodyMedium),
            if (action != null) ...[
              const SizedBox(height: 10),
              Align(alignment: AlignmentDirectional.centerStart, child: action),
            ],
          ],
        ),
      ),
    );
  }
}
