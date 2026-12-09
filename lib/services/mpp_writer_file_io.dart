import 'dart:io';

import 'package:path/path.dart' as p;

import 'mpp_writer_settings.dart';

Future<String> validateMppWriterFile(String path, MppWriterFile file) async {
  final extension = file == MppWriterFile.jar ? '.jar' : '.lic';
  final label = file == MppWriterFile.jar
      ? 'Aspose.Tasks JAR'
      : 'Aspose.Tasks 许可证';
  if (path.isEmpty ||
      !p.isAbsolute(path) ||
      p.extension(path).toLowerCase() != extension) {
    throw MppWriterSettingsException('请选择本地的 $label 文件（$extension）。');
  }
  if (file == MppWriterFile.jar &&
      path.contains(Platform.isWindows ? ';' : ':')) {
    throw const MppWriterSettingsException('JAR 路径包含 Java 类路径分隔符，请将文件移动到其他目录。');
  }
  try {
    final stat = await FileStat.stat(path);
    if (stat.type == FileSystemEntityType.file && stat.size > 0) {
      // Check access without reading or copying the license or SDK contents.
      final handle = await File(path).open();
      await handle.close();
      return path;
    }
  } on FileSystemException {
    // Give the same hint when the file exists but is not readable.
  }
  throw MppWriterSettingsException('$label 文件不存在或无法读取，请重新选择。');
}
