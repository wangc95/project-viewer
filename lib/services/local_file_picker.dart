import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

Future<PlatformFile?> pickLocalFile({
  required String dialogTitle,
  required List<String> allowedExtensions,
}) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
    // The runner is not sandboxed; macOS still enforces file permissions.
    await FilePicker.skipEntitlementsChecks();
  }
  return FilePicker.pickFile(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: allowedExtensions,
  );
}
