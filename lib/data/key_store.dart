import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where API keys live. Keys are secrets: they go to the platform keystore
/// (Android Keystore-backed encrypted storage), never to the settings JSON and
/// never to logs.
abstract class KeyStore {
  Future<String> readGeminiKey();
  Future<void> writeGeminiKey(String value);
  Future<String> readOpenAiKey();
  Future<void> writeOpenAiKey(String value);
}

class SecureKeyStore implements KeyStore {
  SecureKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _geminiKey = 'gemini_api_key';
  static const _openAiKey = 'openai_api_key';

  final FlutterSecureStorage _storage;

  @override
  Future<String> readGeminiKey() async =>
      (await _storage.read(key: _geminiKey)) ?? '';

  @override
  Future<void> writeGeminiKey(String value) =>
      _storage.write(key: _geminiKey, value: value);

  @override
  Future<String> readOpenAiKey() async =>
      (await _storage.read(key: _openAiKey)) ?? '';

  @override
  Future<void> writeOpenAiKey(String value) =>
      _storage.write(key: _openAiKey, value: value);
}

class InMemoryKeyStore implements KeyStore {
  InMemoryKeyStore({this.gemini = '', this.openAi = ''});

  String gemini;
  String openAi;

  @override
  Future<String> readGeminiKey() async => gemini;

  @override
  Future<void> writeGeminiKey(String value) async => gemini = value;

  @override
  Future<String> readOpenAiKey() async => openAi;

  @override
  Future<void> writeOpenAiKey(String value) async => openAi = value;
}
