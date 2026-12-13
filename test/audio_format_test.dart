import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mofarregh/util/audio_format.dart';

void main() {
  test('sniffs WhatsApp Ogg/Opus from the header', () {
    final header = [...'OggS'.codeUnits, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    expect(audioExtensionFromBytes(header), 'ogg');
  });

  test('sniffs mp3, wav, m4a and webm', () {
    expect(audioExtensionFromBytes([0xFF, 0xFB, 0x90, 0x64, ...List.filled(12, 0)]), 'mp3');
    expect(audioExtensionFromBytes([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVE'.codeUnits, 0, 0, 0, 0]), 'wav');
    expect(audioExtensionFromBytes([0, 0, 0, 0x20, ...'ftyp'.codeUnits, ...'M4A '.codeUnits]), 'm4a');
    expect(audioExtensionFromBytes([0x1A, 0x45, 0xDF, 0xA3, ...List.filled(12, 0)]), 'webm');
  });

  test('keeps a usable extension from the file name', () async {
    expect(await resolveAudioExtension('/nope.mp3', 'lecture.m4a'), 'm4a');
    expect(await resolveAudioExtension('/nope.mp3', 'note.opus'), 'ogg');
  });

  test('falls back to the bytes when the name has no extension', () async {
    final dir = await Directory.systemTemp.createTemp('mofarregh_fmt');
    final file = File('${dir.path}/shared-audio-1');
    await file.writeAsBytes([...'OggS'.codeUnits, ...List.filled(20, 0)]);
    expect(await resolveAudioExtension(file.path, 'shared-audio-1'), 'ogg');
    await dir.delete(recursive: true);
  });
}
