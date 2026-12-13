import 'dart:io';

/// WhatsApp and other apps sometimes share audio with a generic mime type and a
/// missing or wrong extension, so the real format is read from the file header.
String? audioExtensionFromBytes(List<int> header) {
  if (header.length < 12) return null;
  bool startsWith(String ascii) {
    for (var i = 0; i < ascii.length; i++) {
      if (header[i] != ascii.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (startsWith('OggS')) return 'ogg'; // WhatsApp voice notes: Ogg/Opus
  if (startsWith('RIFF')) return 'wav';
  if (startsWith('ID3')) return 'mp3';
  if (startsWith('fLaC')) return 'flac';
  if (header[0] == 0xFF && (header[1] & 0xE0) == 0xE0) return 'mp3';
  // MP4/M4A: '....ftyp' at offset 4
  if (header[4] == 0x66 &&
      header[5] == 0x74 &&
      header[6] == 0x79 &&
      header[7] == 0x70) {
    return 'm4a';
  }
  // Matroska/WebM
  if (header[0] == 0x1A &&
      header[1] == 0x45 &&
      header[2] == 0xDF &&
      header[3] == 0xA3) {
    return 'webm';
  }
  return null;
}

const _knownAudioExtensions = {
  'mp3',
  'm4a',
  'wav',
  'ogg',
  'opus',
  'flac',
  'aac',
  'amr',
  'webm',
  'mp4',
  'mpeg',
  'mpga',
};

/// The extension to store the file under: the name's own extension when it is a
/// real audio one, otherwise whatever the bytes say, otherwise `mp3`.
Future<String> resolveAudioExtension(String path, String name) async {
  final fromName = name.contains('.')
      ? name.split('.').last.toLowerCase()
      : '';
  if (_knownAudioExtensions.contains(fromName)) {
    // `.opus` files are Ogg containers; keep `.ogg` for the engine's mime map.
    return fromName == 'opus' ? 'ogg' : fromName;
  }

  try {
    final file = File(path);
    final handle = await file.open();
    try {
      final header = await handle.read(16);
      final sniffed = audioExtensionFromBytes(header);
      if (sniffed != null) return sniffed;
    } finally {
      await handle.close();
    }
  } on FileSystemException {
    // Fall through to the generic default.
  }
  return 'mp3';
}
