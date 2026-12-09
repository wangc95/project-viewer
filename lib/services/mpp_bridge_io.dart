import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'project_importer.dart';

const maxMppBytes = 200 * 1024 * 1024;
const maxMppJsonBytes = 64 * 1024 * 1024;

bool get supportsMpp =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

Future<String> readMpp(Uint8List bytes) async {
  if (!supportsMpp) throw const ProjectImportException('请在桌面版中打开 MPP 文件。');
  const magic = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
  if (bytes.length < magic.length ||
      !List.generate(8, (i) => bytes[i] == magic[i]).every((b) => b)) {
    throw const ProjectImportException('文件不是有效的 MPP / MPT 二进制文件，或文件已损坏。');
  }
  final runtime = await LocalMppRuntime.locate();
  final work = await Directory.systemTemp.createTemp('projectviewer-mpp-');
  try {
    final input = File(p.join(work.path, 'input.mpp'));
    final output = File(p.join(work.path, 'project.json'));
    await input.writeAsBytes(bytes, flush: true);
    final result = await runtime.run('MppParser', [input.path, output.path]);
    if (result.exitCode != 0) {
      throw ProjectImportException(
        result.exitCode == 4 ||
                result.diagnostics.contains('MPP_RESOURCE_LIMIT')
            ? '项目内容超过解析器内存限制，请缩小项目后重试。'
            : '无法解析 MPP 文件，文件可能已损坏、受密码保护或版本不受支持。',
      );
    }
    if (!await output.exists() || await output.length() > maxMppJsonBytes) {
      throw const ProjectImportException('解析结果为空或过大，无法显示此项目。');
    }
    return await output.readAsString();
  } finally {
    await work.delete(recursive: true);
  }
}

class LocalMppRuntime {
  const LocalMppRuntime._(this.directory, this.java);

  final String directory, java;
  static String get classpathSeparator => Platform.isWindows ? ';' : ':';

  static Future<LocalMppRuntime> locate() async {
    final executableDirectory = File(Platform.resolvedExecutable).parent;
    final candidates = [
      if (Platform.environment['PROJECTVIEWER_PARSER_DIR']
          case final String path)
        path,
      // macOS codesign treats directories under Contents/MacOS as bundles.
      if (Platform.isMacOS)
        p.join(executableDirectory.parent.path, 'Resources', 'parser'),
      p.join(executableDirectory.path, 'parser'),
      p.join(Directory.current.path, 'build', 'mpp-parser'),
    ];
    for (final candidate in candidates) {
      if (!await File(p.join(candidate, 'projectviewer-mpp-parser.jar'))
          .exists()) {
        continue;
      }
      final java = p.join(
        candidate,
        'runtime',
        'bin',
        Platform.isWindows ? 'java.exe' : 'java',
      );
      if (!await File(java).exists()) {
        throw const ProjectImportException('解析器的 Java 运行时缺失，请重新安装完整桌面包。');
      }
      return LocalMppRuntime._(candidate, java);
    }
    throw const ProjectImportException(
      '本地 MPP 解析组件缺失，请安装包含解析器的桌面包；开发环境请运行 scripts/build-mpp-parser.sh。',
    );
  }

  Future<({int exitCode, String output, String diagnostics})> run(
    String entry,
    List<String> arguments, {
    String? extraJar,
  }) async {
    final classpath = [
      p.join(directory, 'projectviewer-mpp-parser.jar'),
      p.join(directory, 'lib', '*'),
      ?extraJar,
    ].join(classpathSeparator);
    Process? process;
    try {
      process = await Process.start(java, [
        '-Xmx512m',
        '-Djava.awt.headless=true',
        '-Dfile.encoding=UTF-8',
        '-Dstdout.encoding=UTF-8',
        '-Dstderr.encoding=UTF-8',
        '-cp',
        classpath,
        'com.projectviewer.parser.$entry',
        ...arguments,
      ], runInShell: false);
      final stdout = _boundedOutput(process.stdout, 256 * 1024);
      final stderr = _boundedOutput(process.stderr, 8192);
      final code = await process.exitCode.timeout(
        const Duration(seconds: 90),
        onTimeout: () {
          process!.kill(ProcessSignal.sigkill);
          throw const ProjectImportException('本地 MPP 处理超时，请检查文件或尝试较小的项目。');
        },
      );
      return (exitCode: code, output: await stdout, diagnostics: await stderr);
    } on ProcessException {
      throw const ProjectImportException('无法启动本地 MPP 解析器，请检查运行权限或重新安装。');
    } finally {
      if (process != null) {
        await process.exitCode;
      }
    }
  }

  static Future<String> _boundedOutput(
    Stream<List<int>> stream,
    int limit,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      final remaining = limit - bytes.length;
      if (remaining > 0) bytes.add(chunk.take(remaining).toList());
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }
}
