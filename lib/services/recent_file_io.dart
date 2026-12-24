import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'project_importer.dart';

Future<Uint8List> readRecentFile(String path) async {
  final file = File(path);
  if (await file.length() > 200 * 1024 * 1024) {
    throw const ProjectImportException('请选择小于 200 MB 的项目文件。');
  }
  return file.readAsBytes();
}

Future<int> localFileLength(String path) => File(path).length();

Future<String> localFileSha256(String path) async {
  final file = File(path);
  final size = await file.length();
  if (size == 0 || size > 200 * 1024 * 1024) {
    throw const ProjectImportException('请选择小于 200 MB 的有效项目文件。');
  }
  final digest = await sha256.bind(file.openRead(0, size)).first;
  return digest.toString();
}
