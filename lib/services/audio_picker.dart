import 'package:file_picker/file_picker.dart';

import 'transcription_engine.dart';

class PickedAudio {
  const PickedAudio({
    required this.path,
    required this.name,
    required this.bytes,
  });

  final String path;
  final String name;
  final int bytes;
}

/// Wraps the system file picker so the UI and tests share one seam.
abstract class AudioPicker {
  Future<PickedAudio?> pick();
}

class FilePickerAudioPicker implements AudioPicker {
  @override
  Future<PickedAudio?> pick() async {
    final file = await FilePicker.pickFile(type: FileType.audio);
    if (file == null) return null;
    final path = file.path;
    if (path == null) {
      throw const EngineException(
        'مش قادر أوصل لمسار الملف. جرّب تختار الملف من مجلد تاني.',
      );
    }
    final bytes = file.lengthSync() ?? await file.length() ?? 0;
    return PickedAudio(path: path, name: file.name, bytes: bytes);
  }
}
