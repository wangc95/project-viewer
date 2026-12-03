import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Receives file-manager requests, including requests sent to an existing window.
class DesktopFiles {
  static const channel = MethodChannel('projectviewer/files');

  Future<List<String>> listen(
    Future<void> Function(List<String>) onOpen,
  ) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) {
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
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
      channel.setMethodCallHandler(null);
    }
  }
}
