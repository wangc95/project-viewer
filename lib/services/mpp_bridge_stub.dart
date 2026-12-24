import 'dart:typed_data';

import '../models/project.dart';
import 'project_importer.dart';

bool get supportsMpp => false;

Future<void> prewarmMppParser() async {}

Future<void> shutdownMppParser() async {}

Future<String> readMpp(Uint8List bytes) async =>
    throw const ProjectImportException(
      'MPP / MPT 文件请使用 ProjectViewer 桌面版打开。浏览器版支持 XML（MSPDI），不会上传文件到服务器。',
    );

Future<String> readMppFile(String path) async =>
    throw const ProjectImportException(
      'MPP / MPT 文件请使用 ProjectViewer 桌面版打开。浏览器版支持 XML（MSPDI），不会上传文件到服务器。',
    );

Future<Project> readMppProject(Uint8List bytes, String name) async =>
    throw const ProjectImportException(
      'MPP / MPT 文件请使用 ProjectViewer 桌面版打开。浏览器版支持 XML（MSPDI），不会上传文件到服务器。',
    );

Future<Project> readMppProjectFile(String path, String name) async =>
    throw const ProjectImportException(
      'MPP / MPT 文件请使用 ProjectViewer 桌面版打开。浏览器版支持 XML（MSPDI），不会上传文件到服务器。',
    );
