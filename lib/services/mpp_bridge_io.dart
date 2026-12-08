import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'project_importer.dart';

bool get supportsMpp =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

Future<String> readMpp(Uint8List bytes) async {
  if (!supportsMpp) throw const ProjectImportException('请在桌面版中打开 MPP 文件。');
  const magic = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
  if (bytes.length < magic.length ||
      !List.generate(8, (i) => bytes[i] == magic[i]).every((b) => b)) {
    throw const ProjectImportException('文件不是有效的 MPP / MPT 二进制文件，或文件已损坏。');
  }
  final executableDirectory = Directory(Platform.resolvedExecutable).parent;
  final candidates = [
    if (Platform.environment['PROJECTVIEWER_PARSER_DIR'] case final String path)
      Directory(path),
    // A macOS .app keeps the parser in Contents/Resources: codesign treats
    // every subdirectory of Contents/MacOS as a nested bundle and rejects the
    // data-only folders there, such as the license notices.
    if (Platform.isMacOS)
      Directory(
        '${executableDirectory.parent.path}/Resources/parser',
      ),
    Directory('${executableDirectory.path}/parser'),
    Directory('${Directory.current.path}/build/mpp-parser'),
  ];
  Directory? parser;
  for (final candidate in candidates) {
    if (await File('${candidate.path}/projectviewer-mpp-parser.jar').exists()) {
      parser = candidate;
      break;
    }
  }
  if (parser == null) {
    throw const ProjectImportException(
      '本地 MPP 解析组件缺失，请安装包含解析器的桌面包；开发环境请运行 scripts/build-mpp-parser.sh。',
    );
  }
  final java = File(
    '${parser.path}/runtime/bin/${Platform.isWindows ? 'java.exe' : 'java'}',
  );
  if (!await java.exists()) {
    throw const ProjectImportException('解析器的 Java 运行时缺失，请重新安装完整桌面包。');
  }
  final work = await Directory.systemTemp.createTemp('projectviewer-mpp-');
  Process? process;
  try {
    final input = File('${work.path}/input.mpp');
    final output = File('${work.path}/project.json');
    await input.writeAsBytes(bytes, flush: true);
    process = await Process.start(java.path, [
      '-Xmx512m',
      '-Djava.awt.headless=true',
      '-Dfile.encoding=UTF-8',
      '-cp',
      '${parser.path}/projectviewer-mpp-parser.jar${Platform.isWindows ? ';' : ':'}${parser.path}/lib/*',
      'com.projectviewer.parser.MppParser',
      input.path,
      output.path,
    ], runInShell: false);
    // Drain logs without exposing project content and without unbounded buffering.
    String errorCode = '';
    final stdoutDone = process.stdout.drain<void>();
    final stderrDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((chunk) {
          if (chunk.contains('MPP_RESOURCE_LIMIT')) errorCode = 'limit';
        });
    final code = await process.exitCode.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        process!.kill(ProcessSignal.sigkill);
        throw const ProjectImportException('MPP 解析超时，请检查文件或尝试较小的项目。');
      },
    );
    await stdoutDone;
    await stderrDone;
    if (code != 0) {
      throw ProjectImportException(
        errorCode == 'limit' || code == 4
            ? '项目内容超过解析器内存限制，请缩小项目后重试。'
            : '无法解析 MPP 文件，文件可能已损坏、受密码保护或版本不受支持。',
      );
    }
    if (!await output.exists() || await output.length() > 64 * 1024 * 1024) {
      throw const ProjectImportException('解析结果为空或过大，无法显示此项目。');
    }
    return await output.readAsString();
  } on ProcessException {
    throw const ProjectImportException('无法启动本地 MPP 解析器，请检查运行权限或重新安装。');
  } finally {
    if (process != null) {
      process.kill();
      await process.exitCode;
    }
    await work.delete(recursive: true);
  }
}
