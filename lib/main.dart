import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/key_store.dart';
import 'data/settings_store.dart';
import 'data/transcript_store.dart';
import 'services/audio_picker.dart';
import 'services/audio_store.dart';
import 'services/overlay_controller.dart';
import 'services/share_source.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final documents = await getApplicationDocumentsDirectory();
  final root = Directory(p.join(documents.path, 'mofarregh'));
  final audioDirectory = Directory(p.join(root.path, 'audio'));
  final transcriptsDirectory = Directory(p.join(root.path, 'transcripts'));
  await audioDirectory.create(recursive: true);
  await transcriptsDirectory.create(recursive: true);

  runApp(
    MofarreghApp(
      transcripts: JsonTranscriptStore(transcriptsDirectory),
      settingsStore: JsonSettingsStore(File(p.join(root.path, 'settings.json'))),
      audioPicker: FilePickerAudioPicker(),
      audioStore: FileAudioStore(audioDirectory),
      keyStore: SecureKeyStore(),
      shareSource: PlatformShareSource(),
      overlay: PlatformOverlayController(),
    ),
  );
}
