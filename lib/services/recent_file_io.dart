import 'dart:io';
import 'dart:typed_data';

import 'project_importer.dart';

Future<Uint8List> readRecentFile(String path) async {
  final file = File(path);
  if (await file.length() > 200 * 1024 * 1024) {
    throw const ProjectImportException('请选择小于 200 MB 的项目文件。');
  }
  return file.readAsBytes();
}
