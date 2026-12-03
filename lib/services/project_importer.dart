import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/project.dart';
import 'mpp_bridge_stub.dart'
    if (dart.library.io) 'mpp_bridge_io.dart'
    as bridge;

class ProjectImportException implements Exception {
  const ProjectImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class ProjectImporter {
  static bool get supportsMpp => bridge.supportsMpp;
  static Future<Project> read(Uint8List bytes, String name) async {
    if (bytes.isEmpty) throw const ProjectImportException('文件为空，请选择有效项目文件。');
    if (bytes.length > 200 * 1024 * 1024) {
      throw const ProjectImportException('请选择小于 200 MB 的项目文件。');
    }
    final extension = name.split('.').last.toLowerCase();
    if (extension == 'mpp' || extension == 'mpt') {
      final data = await bridge.readMpp(bytes);
      return compute(_decodeMpp, (data, name));
    }
    if (extension == 'xml') return compute(_decodeXml, (bytes, name));
    throw const ProjectImportException('当前支持 MPP、MPT 和 XML（MSPDI）；暂不支持此文件格式。');
  }

  static Project _decodeXml((Uint8List, String) input) =>
      Project.fromXml(utf8.decode(input.$1), input.$2);
  static Project _decodeMpp((String, String) input) =>
      Project.fromMppJson(input.$1, input.$2);
}
