import 'dart:math';

/// Human readable size, e.g. `12.4 ميجا`.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes بايت';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(0)} كيلو';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} ميجا';
  return '${(mb / 1024).toStringAsFixed(2)} جيجا';
}

String _two(int value) => value.toString().padLeft(2, '0');

/// `2026/12/13 - 02:35`
String formatTimestamp(DateTime value) {
  final local = value.toLocal();
  return '${local.year}/${_two(local.month)}/${_two(local.day)}'
      ' - ${_two(local.hour)}:${_two(local.minute)}';
}

bool looksArabic(String text) => RegExp(r'[\u0600-\u06FF]').hasMatch(text);

String languageLabel(String hint) {
  switch (hint) {
    case 'ar-EG':
      return 'عربي (مصر)';
    case 'en-US':
      return 'إنجليزي';
    default:
      return 'تلقائي';
  }
}

/// Short, sortable, collision-resistant enough for one device.
String newId() {
  final random = Random.secure();
  final suffix = List.generate(4, (_) => random.nextInt(0x10000).toRadixString(16).padLeft(4, '0')).join();
  return '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-$suffix';
}
