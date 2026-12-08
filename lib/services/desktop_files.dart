import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Receives file-manager requests, including requests sent to an existing window.
class DesktopFiles {
  static const channel = MethodChannel('projectviewer/files');

  /// Runners that implement the native file channel.
  static bool get _native =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<List<String>> listen(
    Future<void> Function(List<String>) onOpen,
  ) async {
    if (!_native) {
      return const [];
    }
    channel.setMethodCallHandler((call) async {
      if (call.method == 'openFiles') {
        await onOpen((call.arguments as List).cast<String>());
      }
    });
    try {
      return await channel.invokeListMethod<String>('ready') ?? const [];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  void dispose() {
    if (_native) {
      channel.setMethodCallHandler(null);
    }
  }
}
