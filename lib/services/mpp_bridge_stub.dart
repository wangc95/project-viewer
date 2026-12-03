import 'dart:typed_data';

import 'project_importer.dart';

bool get supportsMpp => false;
Future<String> readMpp(Uint8List bytes) async =>
    throw const ProjectImportException(
      'MPP / MPT 文件请使用 ProjectViewer 桌面版打开。浏览器版支持 XML（MSPDI），不会上传文件到服务器。',
    );
