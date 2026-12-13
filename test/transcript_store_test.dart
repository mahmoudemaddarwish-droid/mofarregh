import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mofarregh/data/transcript_store.dart';
import 'package:mofarregh/models/transcript.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mofarregh_store_test');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Transcript sample(String id, String title, DateTime createdAt) => Transcript(
    id: id,
    title: title,
    sourceName: '$id.mp3',
    bytes: 1024,
    createdAt: createdAt,
    languageHint: 'ar-EG',
    engineId: 'gemini',
    status: TranscriptStatus.done,
    text: 'نص $title',
  );

  test('round-trips transcripts and lists newest first', () async {
    final store = JsonTranscriptStore(directory);
    await store.save(sample('a', 'محاضرة أولى', DateTime(2026, 12, 1)));
    await store.save(sample('b', 'محاضرة تانية', DateTime(2026, 12, 5)));

    final items = await store.list();

    expect(items.map((t) => t.id), ['b', 'a']);
    expect(items.first.text, 'نص محاضرة تانية');
    expect(items.first.languageHint, 'ar-EG');
    expect(items.first.status, TranscriptStatus.done);
  });

  test('persists across store instances', () async {
    await JsonTranscriptStore(directory).save(
      sample('c', 'محاضرة تالتة', DateTime(2026, 12, 6)),
    );

    final reopened = await JsonTranscriptStore(directory).list();

    expect(reopened.single.title, 'محاضرة تالتة');
  });

  test('deletes a transcript file', () async {
    final store = JsonTranscriptStore(directory);
    await store.save(sample('d', 'محاضرة رابعة', DateTime(2026, 12, 7)));

    await store.delete('d');

    expect(await store.list(), isEmpty);
  });

  test('ignores a corrupt file instead of failing the whole list', () async {
    final store = JsonTranscriptStore(directory);
    await store.save(sample('e', 'محاضرة خامسة', DateTime(2026, 12, 8)));
    await File('${directory.path}/broken.json').writeAsString('{not json');

    final items = await store.list();

    expect(items.map((t) => t.id), ['e']);
  });

  test('keeps a failed status and its error message', () async {
    final store = JsonTranscriptStore(directory);
    await store.save(
      sample('f', 'محاضرة سادسة', DateTime(2026, 12, 9)).copyWith(
        status: TranscriptStatus.failed,
        error: 'المفتاح مرفوض',
        text: '',
      ),
    );

    final reloaded = (await store.list()).single;

    expect(reloaded.status, TranscriptStatus.failed);
    expect(reloaded.error, 'المفتاح مرفوض');
  });
}
