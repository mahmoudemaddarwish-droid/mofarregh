import 'package:material_ui/material_ui.dart';

import 'data/key_store.dart';
import 'data/settings_store.dart';
import 'data/transcript_store.dart';
import 'services/audio_picker.dart';
import 'services/audio_store.dart';
import 'services/engine_factory.dart';
import 'services/overlay_controller.dart';
import 'services/share_source.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

class MofarreghApp extends StatelessWidget {
  const MofarreghApp({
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
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'مُفرِّغ',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomePage(
        transcripts: transcripts,
        settingsStore: settingsStore,
        audioPicker: audioPicker,
        audioStore: audioStore,
        keyStore: keyStore,
        shareSource: shareSource,
        keyValidator: keyValidator,
        overlay: overlay,
        engineBuilder: engineBuilder,
      ),
    );
  }
}
