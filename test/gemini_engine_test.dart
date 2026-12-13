import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mofarregh/services/gemini_engine.dart';
import 'package:mofarregh/services/transcription_engine.dart';

/// Gemini answers with `application/json; charset=UTF-8`; mirroring that here
/// keeps the tests honest about Arabic text decoding.
http.Response _json(Object body, int status) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _transcriptResponse(String text) => {
  'candidates': [
    {
      'content': {
        'parts': [
          {'audioTranscription': {'text': text}},
        ],
      },
    },
  ],
};

void main() {
  late Directory directory;
  late File audio;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mofarregh_engine_test');
    audio = File('${directory.path}/lecture.mp3');
    await audio.writeAsBytes(List<int>.filled(4096, 7));
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test('sends small files inline and returns the transcript text', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json(_transcriptResponse('محاضرة عن شبكات الحاسب'), 200);
    });

    final engine = GeminiEngine(
      apiKey: 'test-key',
      client: client,
      inlineLimitBytes: 1024 * 1024,
    );

    final result = await engine.transcribe(
      audio: audio,
      languageHint: 'ar-EG',
    );

    expect(result.text, 'محاضرة عن شبكات الحاسب');
    expect(
      captured.url.toString(),
      contains('models/gemini-transcribe-1:generateContent'),
    );
    expect(captured.headers['x-goog-api-key'], 'test-key');

    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    final contents = body['contents'] as List;
    final part =
        (contents.first as Map)['parts'][0] as Map<String, dynamic>;
    expect(part.containsKey('inlineData'), isTrue);
    final config =
        (body['generationConfig'] as Map)['audioTranscriptionConfig']
            as Map<String, dynamic>;
    expect(config['languageCodes'], ['ar-EG']);
    expect(config['mode'], 'VERBATIM');
  });

  test('uploads large files through the Files API then transcribes', () async {
    final calls = <String>[];
    Map<String, dynamic>? generateBody;

    final client = MockClient((request) async {
      calls.add('${request.method} ${request.url}');

      if (request.url.path == '/upload/v1beta/files') {
        return http.Response(
          '',
          200,
          headers: {'x-goog-upload-url': 'https://upload.example/session'},
        );
      }
      if (request.url.toString() == 'https://upload.example/session') {
        return _json({
          'file': {
            'uri': 'https://generativelanguage.example/v1beta/files/abc',
            'state': 'ACTIVE',
          },
        }, 200);
      }
      generateBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(_transcriptResponse('نص المحاضرة كامل'), 200);
    });

    final engine = GeminiEngine(
      apiKey: 'test-key',
      client: client,
      inlineLimitBytes: 512,
    );

    final result = await engine.transcribe(audio: audio, languageHint: 'auto');

    expect(result.text, 'نص المحاضرة كامل');
    expect(
      calls.where((c) => c.contains('upload.example')).length,
      1,
      reason: 'the bytes should be uploaded to the session exactly once',
    );
    final part =
        ((generateBody!['contents'] as List).first as Map)['parts'][0]
            as Map<String, dynamic>;
    expect(
      (part['fileData'] as Map<String, dynamic>)['fileUri'],
      'https://generativelanguage.example/v1beta/files/abc',
    );
    final config =
        (generateBody!['generationConfig'] as Map)['audioTranscriptionConfig']
            as Map<String, dynamic>;
    expect(
      config.containsKey('languageCodes'),
      isFalse,
      reason: 'auto detection must not pin a language',
    );
  });

  test('reports a rejected key in plain Arabic', () async {
    final client = MockClient(
      (_) async => _json({
        'error': {'message': 'API key not valid. Please pass a valid API key.'},
      }, 400),
    );
    final engine = GeminiEngine(apiKey: 'bad', client: client);

    await expectLater(
      engine.transcribe(audio: audio, languageHint: 'auto'),
      throwsA(
        isA<EngineException>().having(
          (e) => e.message,
          'message',
          allOf(contains('المفتاح مرفوض'), contains('API key not valid')),
        ),
      ),
    );
  });

  test('refuses to run without a key', () async {
    final engine = GeminiEngine(
      apiKey: '  ',
      client: MockClient((_) async {
        fail('no request should be made without a key');
      }),
    );

    await expectLater(
      engine.transcribe(audio: audio, languageHint: 'auto'),
      throwsA(isA<EngineException>()),
    );
  });

  test('treats an empty transcript as an error the user can read', () async {
    final client = MockClient(
      (_) async => _json({
        'candidates': [
          {'content': {'parts': <dynamic>[]}},
        ],
      }, 200),
    );
    final engine = GeminiEngine(apiKey: 'k', client: client);

    await expectLater(
      engine.transcribe(audio: audio, languageHint: 'auto'),
      throwsA(
        isA<EngineException>().having(
          (e) => e.message,
          'message',
          contains('نص فاضي'),
        ),
      ),
    );
  });

  test('maps file extensions to audio mime types', () {
    expect(mimeTypeForPath('/x/lecture.mp3'), 'audio/mp3');
    expect(mimeTypeForPath('/x/lecture.M4A'), 'audio/m4a');
    expect(mimeTypeForPath('/x/lecture.wav'), 'audio/wav');
    expect(mimeTypeForPath('/x/lecture.unknown'), 'audio/mp3');
  });
}
