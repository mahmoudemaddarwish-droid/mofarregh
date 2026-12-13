import 'package:material_ui/material_ui.dart';

import '../data/settings_store.dart';
import '../services/overlay_controller.dart';
import '../models/settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.settings,
    required this.store,
    this.overlay = const NoOverlayController(),
  });

  final AppSettings settings;
  final SettingsStore store;
  final OverlayController overlay;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late AppSettings _settings = widget.settings;
  late final TextEditingController _geminiKey = TextEditingController(
    text: widget.settings.geminiApiKey,
  );
  late final TextEditingController _openaiKey = TextEditingController(
    text: widget.settings.openaiApiKey,
  );
  late final TextEditingController _baseUrl = TextEditingController(
    text: widget.settings.openaiBaseUrl,
  );
  late final TextEditingController _model = TextEditingController(
    text: widget.settings.openaiModel,
  );

  @override
  void dispose() {
    _geminiKey.dispose();
    _openaiKey.dispose();
    _baseUrl.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final updated = _settings.copyWith(
      geminiApiKey: _geminiKey.text.trim(),
      openaiApiKey: _openaiKey.text.trim(),
      openaiBaseUrl: _baseUrl.text.trim().isEmpty
          ? 'https://api.groq.com/openai/v1'
          : _baseUrl.text.trim(),
      openaiModel: _model.text.trim().isEmpty
          ? 'whisper-large-v3-turbo'
          : _model.text.trim(),
    );
    await widget.store.save(updated);
    if (!mounted) return;
    Navigator.of(context).pop(updated);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text('محرك التفريغ', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          _EngineTile(
            value: EngineIds.gemini,
            title: 'Gemini Transcribe 1 (جوجل)',
            subtitle: '~\$0.19 لكل ساعة · يقبل ملفات لحد 8 ساعات بدون تقسيم',
            selected: _settings.engineId,
            onChanged: _selectEngine,
          ),
          const SizedBox(height: 8),
          _EngineTile(
            value: EngineIds.openaiCompatible,
            title: 'خدمة متوافقة مع OpenAI (Groq / OpenAI)',
            subtitle: '~\$0.04/ساعة على Groq · حد أقصى 25 ميجا للملف',
            selected: _settings.engineId,
            onChanged: _selectEngine,
          ),
          const SizedBox(height: 8),
          _EngineTile(
            value: EngineIds.onDevice,
            title: 'على الجهاز (whisper.cpp)',
            subtitle: 'مش متفعّل في النسخة دي · محتاج موديل 575 ميجا',
            selected: _settings.engineId,
            onChanged: null,
          ),
          const SizedBox(height: 24),
          Text('مفاتيح الخدمات', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          TextField(
            controller: _geminiKey,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'مفتاح Gemini API',
              helperText: 'من aistudio.google.com/apikey',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _openaiKey,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'مفتاح Groq / OpenAI',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _baseUrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'عنوان الخدمة',
              helperText: 'Groq: https://api.groq.com/openai/v1',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _model,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'اسم الموديل',
              helperText: 'Groq: whisper-large-v3-turbo · OpenAI: gpt-transcribe',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          Text('الطبقة العائمة', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              leading: const Icon(Icons.picture_in_picture_alt_outlined),
              title: const Text('اعرض النص فوق واتساب'),
              subtitle: const Text(
                'بتظهر كارت صغير فيه حالة التفريغ وبعدها النص، مع نسخ وقفل. '
                'محتاجة صلاحية "الظهور فوق التطبيقات" من إعدادات أندرويد.',
              ),
              trailing: TextButton(
                onPressed: () => widget.overlay.requestPermission(),
                child: const Text('الصلاحية'),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('افتراضيات التفريغ', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _settings.languageHint,
            decoration: const InputDecoration(
              labelText: 'لغة التسجيل',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'auto', child: Text('تلقائي')),
              DropdownMenuItem(value: 'ar-EG', child: Text('عربي (مصر)')),
              DropdownMenuItem(value: 'en-US', child: Text('إنجليزي')),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() => _settings = _settings.copyWith(languageHint: value));
            },
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('وضع SMART (تنظيف وتنسيق تلقائي)'),
            subtitle: const Text(
              'بيشيل كلمات الحشو ويظبط الترقيم. سايبه مقفول لأن المحاضرات '
              'بتنفع أكتر بنص حرفي تعدّله بنفسك.',
            ),
            value: _settings.smartMode,
            onChanged: (value) =>
                setState(() => _settings = _settings.copyWith(smartMode: value)),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'المفاتيح بتتخزن في مجلد التطبيق الخاص على الجهاز، مش بتتبعت '
                'لأي حد غير الخدمة اللي انت اخترتها.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('حفظ')),
        ],
      ),
    );
  }

  void _selectEngine(String value) {
    setState(() => _settings = _settings.copyWith(engineId: value));
  }
}

class _EngineTile extends StatelessWidget {
  const _EngineTile({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onChanged,
  });

  final String value;
  final String title;
  final String subtitle;
  final String selected;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final isSelected = selected == value;
    return Card(
      child: ListTile(
        enabled: enabled,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onTap: enabled ? () => onChanged!(value) : null,
        leading: Icon(
          isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
        ),
        title: Text(title),
        subtitle: Text(subtitle),
      ),
    );
  }
}
