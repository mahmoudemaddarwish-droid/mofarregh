import 'dart:convert';
import 'dart:io';

import '../models/settings.dart';

abstract class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

class JsonSettingsStore implements SettingsStore {
  JsonSettingsStore(this.file);

  final File file;

  @override
  Future<AppSettings> load() async {
    if (!await file.exists()) return const AppSettings();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return AppSettings.fromJson(decoded);
    } on FormatException {
      // Fall through to defaults rather than crashing at launch.
    }
    return const AppSettings();
  }

  @override
  Future<void> save(AppSettings settings) async {
    await file.parent.create(recursive: true);
    // API keys are secrets: they live in the keystore, never in this file.
    final onDisk = settings.copyWith(geminiApiKey: '', openaiApiKey: '');
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(onDisk.toJson()), flush: true);
    await tmp.rename(file.path);
  }
}

class InMemorySettingsStore implements SettingsStore {
  InMemorySettingsStore([this._settings = const AppSettings()]);

  AppSettings _settings;

  @override
  Future<AppSettings> load() async => _settings;

  @override
  Future<void> save(AppSettings settings) async => _settings = settings;
}
