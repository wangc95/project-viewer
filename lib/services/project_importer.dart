import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/project.dart';
import 'mpp_bridge_stub.dart'
    if (dart.library.io) 'mpp_bridge_io.dart'
    as bridge;
import 'recent_file_stub.dart'
    if (dart.library.io) 'recent_file_io.dart'
    as recent_file;

class ProjectImportException implements Exception {
  const ProjectImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class ProjectImporter {
  static bool get supportsMpp => bridge.supportsMpp;
  static Future<void> prewarmMpp() => bridge.prewarmMppParser();
  static Future<void> shutdownMpp() => bridge.shutdownMppParser();

  static Future<Project> read(Uint8List bytes, String name) async {
    if (bytes.isEmpty) throw const ProjectImportException('文件为空，请选择有效项目文件。');
    if (bytes.length > 200 * 1024 * 1024) {
      throw const ProjectImportException('请选择小于 200 MB 的项目文件。');
    }
    final extension = name.split('.').last.toLowerCase();
    if (extension == 'mpp' || extension == 'mpt') {
      return bridge.readMppProject(bytes, name);
    }
    if (extension == 'xml') return compute(_decodeXml, (bytes, name));
    throw const ProjectImportException('当前支持 MPP、MPT 和 XML（MSPDI）；暂不支持此文件格式。');
  }

  static Future<Project> readFile(String path, {String? name}) async {
    final displayName = name ?? path.split(RegExp(r'[/\\]')).last;
    final extension = displayName.split('.').last.toLowerCase();
    if (extension == 'mpp' || extension == 'mpt') {
      return bridge.readMppProjectFile(path, displayName);
    }
    if (extension == 'xml') {
      final bytes = await recent_file.readRecentFile(path);
      return read(bytes, displayName);
    }
    throw const ProjectImportException('当前支持 MPP、MPT 和 XML（MSPDI）；暂不支持此文件格式。');
  }

  static Project _decodeXml((Uint8List, String) input) =>
      Project.fromXml(utf8.decode(input.$1), input.$2);
}
