import 'package:flutter/services.dart';

/// The floating card shown over other apps (WhatsApp, the file manager).
///
/// Android only. Every call is best-effort: a missing permission or a missing
/// plugin must never break the transcription flow, so failures are swallowed
/// and the in-app screen stays the fallback.
abstract class OverlayController {
  Future<bool> canDraw();
  Future<void> requestPermission();
  Future<bool> canPostNotifications();
  Future<void> requestNotifications();
  Future<bool> isIgnoringBattery();
  Future<void> requestBatteryExemption();
  Future<bool> show(String text);
  Future<void> update(String text);
  Future<void> hide();

  /// Tells the native side where the app keeps its transcripts, so the share
  /// service can write a finished transcript without a Dart engine.
  Future<void> setDataRoot(String path) async {}

  /// Hands the API key to the share service, encrypted with an Android
  /// Keystore key. The app keeps its own copy in secure storage.
  Future<void> storeWorkerKey(String key) async {}
}

class NoOverlayController implements OverlayController {
  const NoOverlayController();

  /// Nothing to enable when the floating card is not available on this
  /// platform, so the permission gate and the banner stay out of the way.
  @override
  Future<bool> canDraw() async => true;

  @override
  Future<void> requestPermission() async {}

  @override
  Future<bool> canPostNotifications() async => true;

  @override
  Future<void> requestNotifications() async {}

  @override
  Future<bool> isIgnoringBattery() async => true;

  @override
  Future<void> requestBatteryExemption() async {}

  @override
  Future<bool> show(String text) async => false;

  @override
  Future<void> update(String text) async {}

  @override
  Future<void> hide() async {}

  @override
  Future<void> setDataRoot(String path) async {}

  @override
  Future<void> storeWorkerKey(String key) async {}
}

class PlatformOverlayController implements OverlayController {
  PlatformOverlayController({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('mofarregh/overlay');

  final MethodChannel _channel;

  @override
  Future<bool> canDraw() async {
    try {
      return await _channel.invokeMethod<bool>('canDraw') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> requestPermission() async {
    try {
      await _channel.invokeMethod<void>('requestPermission');
    } on MissingPluginException {
      // Not an Android build.
    } on PlatformException {
      // Ignore: the user can still use the in-app screen.
    }
  }

  @override
  Future<bool> canPostNotifications() async {
    try {
      return await _channel.invokeMethod<bool>('canPostNotifications') ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  @override
  Future<void> requestNotifications() async {
    try {
      await _channel.invokeMethod<void>('requestNotifications');
    } on MissingPluginException {
      // Ignore.
    } on PlatformException {
      // Ignore.
    }
  }

  @override
  Future<bool> isIgnoringBattery() async {
    try {
      return await _channel.invokeMethod<bool>('isIgnoringBattery') ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  @override
  Future<void> requestBatteryExemption() async {
    try {
      await _channel.invokeMethod<void>('requestBatteryExemption');
    } on MissingPluginException {
      // Ignore.
    } on PlatformException {
      // Ignore.
    }
  }

  @override
  Future<bool> show(String text) async {
    try {
      return await _channel.invokeMethod<bool>('show', {'text': text}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> update(String text) async {
    try {
      await _channel.invokeMethod<void>('update', {'text': text});
    } on MissingPluginException {
      // Ignore.
    } on PlatformException {
      // Ignore.
    }
  }

  @override
  Future<void> hide() async {
    try {
      await _channel.invokeMethod<void>('hide');
    } on MissingPluginException {
      // Ignore.
    } on PlatformException {
      // Ignore.
    }
  }

  @override
  Future<void> setDataRoot(String path) async {
    try {
      await _channel.invokeMethod<void>('setDataRoot', {'path': path});
    } on MissingPluginException {
      // Not an Android build.
    } on PlatformException {
      // Ignore.
    }
  }

  @override
  Future<void> storeWorkerKey(String key) async {
    try {
      await _channel.invokeMethod<void>('storeKey', {'key': key});
    } on MissingPluginException {
      // Not an Android build.
    } on PlatformException {
      // Ignore.
    }
  }
}
