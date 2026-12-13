import 'dart:io';

import 'package:path/path.dart' as p;

import 'audio_picker.dart';

/// Keeps a private copy of the picked audio inside the app, so a transcript can
/// be retried even if the user later moves or deletes the original file.
abstract class AudioStore {
  Future<String> save(PickedAudio picked, String id, {String? extension});

  Future<bool> exists(String path);

  Future<void> delete(String path);
}

class FileAudioStore implements AudioStore {
  FileAudioStore(this.directory);

  final Directory directory;

  @override
  Future<String> save(
    PickedAudio picked,
    String id, {
    String? extension,
  }) async {
    await directory.create(recursive: true);
    final suffix = extension ?? p.extension(picked.name);
    final destination = File(p.join(directory.path, '$id.$suffix'));
    final source = File(picked.path);
    if (p.equals(source.absolute.path, destination.absolute.path)) {
      return destination.path;
    }
    await source.copy(destination.path);
    return destination.path;
  }

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<void> delete(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }
}
