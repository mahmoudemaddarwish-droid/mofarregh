import 'dart:async';

import 'package:flutter/services.dart';

import 'audio_picker.dart';

/// Audio handed to the app by another app (WhatsApp, Files, a player).
abstract class ShareSource {
  /// A file the app was launched with, if any.
  Future<List<PickedAudio>> initialShare();

  /// Shares that arrive while the app is already running.
  Stream<PickedAudio> shares();
}

class NoShareSource implements ShareSource {
  const NoShareSource();

  @override
  Future<List<PickedAudio>> initialShare() async => const [];

  @override
  Stream<PickedAudio> shares() => const Stream.empty();
}

/// Talks to the Android activity: the native side copies the `content://` URI
/// into the app cache and hands back a real file path.
class PlatformShareSource implements ShareSource {
  PlatformShareSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('mofarregh/share');

  final MethodChannel _channel;
  final StreamController<PickedAudio> _controller =
      StreamController<PickedAudio>.broadcast();
  bool _listening = false;

  void _ensureListening() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'share') {
        for (final audio in _parse(call.arguments)) {
          _controller.add(audio);
        }
      }
      return null;
    });
  }

  @override
  Future<List<PickedAudio>> initialShare() async {
    _ensureListening();
    try {
      final raw = await _channel.invokeMethod<dynamic>('initialShare');
      return _parse(raw);
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Stream<PickedAudio> shares() {
    _ensureListening();
    return _controller.stream;
  }

  List<PickedAudio> _parse(dynamic raw) {
    if (raw is! List) return const [];
    final items = <PickedAudio>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final path = entry['path'];
      if (path is! String || path.isEmpty) continue;
      items.add(
        PickedAudio(
          path: path,
          name: (entry['name'] as String?) ?? path.split('/').last,
          bytes: (entry['bytes'] as num?)?.toInt() ?? 0,
        ),
      );
    }
    return items;
  }
}
