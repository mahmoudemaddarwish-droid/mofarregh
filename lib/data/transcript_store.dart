import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/transcript.dart';

/// Where transcripts are kept. Two implementations: one on disk for the app,
/// one in memory for tests.
abstract class TranscriptStore {
  Future<List<Transcript>> list();
  Future<void> save(Transcript transcript);
  Future<void> delete(String id);
}

class JsonTranscriptStore implements TranscriptStore {
  JsonTranscriptStore(this.directory);

  final Directory directory;

  Future<Directory> _ensure() async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  File _fileFor(String id) => File(p.join(directory.path, '$id.json'));

  @override
  Future<List<Transcript>> list() async {
    final dir = await _ensure();
    final items = <Transcript>[];
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final decoded = jsonDecode(await entity.readAsString());
        if (decoded is Map<String, dynamic>) {
          items.add(Transcript.fromJson(decoded));
        }
      } on FormatException {
        // A half-written or hand-edited file should not break the whole list.
        continue;
      }
    }
    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  @override
  Future<void> save(Transcript transcript) async {
    await _ensure();
    final file = _fileFor(transcript.id);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(transcript.toJson()), flush: true);
    await tmp.rename(file.path);
  }

  @override
  Future<void> delete(String id) async {
    final file = _fileFor(id);
    if (await file.exists()) {
      await file.delete();
    }
  }
}

class InMemoryTranscriptStore implements TranscriptStore {
  InMemoryTranscriptStore([List<Transcript> seed = const []])
    : _items = {for (final t in seed) t.id: t};

  final Map<String, Transcript> _items;

  @override
  Future<List<Transcript>> list() async {
    final items = _items.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  @override
  Future<void> save(Transcript transcript) async {
    _items[transcript.id] = transcript;
  }

  @override
  Future<void> delete(String id) async {
    _items.remove(id);
  }
}
