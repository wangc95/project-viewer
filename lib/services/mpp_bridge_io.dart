import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:path/path.dart' as p;

import '../models/project.dart';
import 'project_importer.dart';

const maxMppBytes = 200 * 1024 * 1024;
const maxMppJsonBytes = 64 * 1024 * 1024;
const _oleMagic = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];

bool get supportsMpp =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

bool _hasOleMagic(List<int> header) {
  if (header.length < _oleMagic.length) return false;
  for (var i = 0; i < _oleMagic.length; i++) {
    if (header[i] != _oleMagic[i]) return false;
  }
  return true;
}

Future<void> prewarmMppParser() async {
  if (!supportsMpp ||
      Platform.environment.containsKey('FLUTTER_TEST') ||
      Platform.environment['PROJECTVIEWER_SMOKE_TEST'] == '1') {
    return;
  }
  try {
    final runtime = await LocalMppRuntime.locate();
    await _MppParserPool.prewarm(runtime);
  } catch (_) {
    // Prewarming is best-effort; actual opens will surface any runtime errors.
  }
}

Future<void> shutdownMppParser() => _MppParserPool.shutdown();

Future<String> readMpp(Uint8List bytes) async {
  return _withMppBytes(
    bytes,
    (runtime, inputPath, output) async {
      await _parseToFile(runtime, inputPath, output);
      return output.readAsString();
    },
  );
}

Future<String> readMppFile(String path) async {
  return _withMppFile(
    path,
    (runtime, inputPath, output) async {
      await _parseToFile(runtime, inputPath, output);
      return output.readAsString();
    },
  );
}

Future<Project> readMppProject(Uint8List bytes, String name) async {
  return _withMppBytes(
    bytes,
    (runtime, inputPath, output) async {
      await _parseToFile(runtime, inputPath, output);
      return compute(_decodeMppJsonFile, (output.path, name));
    },
  );
}

Future<Project> readMppProjectFile(String path, String name) async {
  return _withMppFile(
    path,
    (runtime, inputPath, output) async {
      await _parseToFile(runtime, inputPath, output);
      return compute(_decodeMppJsonFile, (output.path, name));
    },
  );
}

Project _decodeMppJsonFile((String, String) input) {
  final bytes = File(input.$1).readAsBytesSync();
  final decoded = utf8.decoder.fuse(json.decoder).convert(bytes);
  return Project.fromMppJsonMap(decoded, input.$2);
}

Future<T> _withMppBytes<T>(
  Uint8List bytes,
  Future<T> Function(LocalMppRuntime runtime, String inputPath, File output)
  action,
) async {
  if (!supportsMpp) throw const ProjectImportException('请在桌面版中打开 MPP 文件。');
  if (!_hasOleMagic(bytes)) {
    throw const ProjectImportException('文件不是有效的 MPP / MPT 二进制文件，或文件已损坏。');
  }
  final runtime = await LocalMppRuntime.locate();
  final work = await Directory.systemTemp.createTemp('projectviewer-mpp-');
  try {
    final input = File(p.join(work.path, 'input.mpp'));
    final output = File(p.join(work.path, 'project.json'));
    await input.writeAsBytes(bytes, flush: true);
    return await action(runtime, input.absolute.path, output.absolute);
  } finally {
    await work.delete(recursive: true);
  }
}

Future<T> _withMppFile<T>(
  String path,
  Future<T> Function(LocalMppRuntime runtime, String inputPath, File output)
  action,
) async {
  if (!supportsMpp) throw const ProjectImportException('请在桌面版中打开 MPP 文件。');
  final input = File(path).absolute;
  final int length;
  final List<int> header;
  try {
    length = await input.length();
    if (length == 0) {
      throw const ProjectImportException('文件为空，请选择有效项目文件。');
    }
    if (length > maxMppBytes) {
      throw const ProjectImportException('请选择小于 200 MB 的项目文件。');
    }
    final raf = await input.open();
    try {
      header = await raf.read(_oleMagic.length);
    } finally {
      await raf.close();
    }
  } on ProjectImportException {
    rethrow;
  } on FileSystemException {
    throw const ProjectImportException('无法读取 MPP 文件，请检查文件是否存在及访问权限。');
  }
  if (!_hasOleMagic(header)) {
    throw const ProjectImportException('文件不是有效的 MPP / MPT 二进制文件，或文件已损坏。');
  }
  final runtime = await LocalMppRuntime.locate();
  final work = await Directory.systemTemp.createTemp('projectviewer-mpp-');
  try {
    final output = File(p.join(work.path, 'project.json')).absolute;
    return await action(runtime, input.path, output);
  } finally {
    await work.delete(recursive: true);
  }
}

Future<void> _parseToFile(
  LocalMppRuntime runtime,
  String inputPath,
  File output,
) async {
  await _MppParserPool.parse(runtime, inputPath, output.path);
  if (!await output.exists() || await output.length() > maxMppJsonBytes) {
    throw const ProjectImportException('解析结果为空或过大，无法显示此项目。');
  }
}

abstract final class _MppParserPool {
  static _MppParserWorker? _worker;
  static final Set<String> _unsupportedDirectories = <String>{};
  static Future<void> _queue = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  static Future<void> prewarm(LocalMppRuntime runtime) => _serialized(() async {
    if (_unsupportedDirectories.contains(runtime.directory)) return;
    await _ensureWorker(runtime);
  });

  static Future<void> shutdown() => _serialized(() async {
    final current = _worker;
    _worker = null;
    if (current != null) {
      await current.close();
    }
  });

  static Future<void> parse(
    LocalMppRuntime runtime,
    String inputPath,
    String outputPath,
  ) => _serialized(() async {
    if (_unsupportedDirectories.contains(runtime.directory)) {
      await _runOneShot(runtime, inputPath, outputPath);
      return;
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      final worker = await _ensureWorker(runtime);
      if (worker == null) {
        await _runOneShot(runtime, inputPath, outputPath);
        return;
      }
      try {
        await worker.parse(inputPath, outputPath);
        return;
      } on _WorkerRestartRequired {
        if (identical(_worker, worker)) _worker = null;
        await worker.kill();
        if (attempt == 1) {
          await _runOneShot(runtime, inputPath, outputPath);
          return;
        }
      } on ProjectImportException {
        if (worker.isClosed && identical(_worker, worker)) {
          _worker = null;
        }
        rethrow;
      }
    }
  });

  static Future<_MppParserWorker?> _ensureWorker(
    LocalMppRuntime runtime,
  ) async {
    final existing = _worker;
    if (existing != null) {
      if (!existing.isClosed && existing.directory == runtime.directory) {
        return existing;
      }
      _worker = null;
      await existing.close();
    }
    try {
      final started = await _MppParserWorker.start(runtime);
      _worker = started;
      return started;
    } on _WorkerUnsupportedException {
      _unsupportedDirectories.add(runtime.directory);
      return null;
    }
  }

  static Future<void> _runOneShot(
    LocalMppRuntime runtime,
    String inputPath,
    String outputPath,
  ) async {
    final result = await runtime.run('MppParser', [inputPath, outputPath]);
    if (result.exitCode != 0) {
      throw ProjectImportException(
        result.exitCode == 4 ||
                result.diagnostics.contains('MPP_RESOURCE_LIMIT')
            ? '项目内容超过解析器内存限制，请缩小项目后重试。'
            : '无法解析 MPP 文件，文件可能已损坏、受密码保护或版本不受支持。',
      );
    }
  }
}

class _WorkerUnsupportedException implements Exception {
  const _WorkerUnsupportedException();
}

class _WorkerRestartRequired implements Exception {
  const _WorkerRestartRequired();
}

class _MppParserWorker {
  _MppParserWorker._(this.directory, this._process) {
    _stdoutSub = _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _onLine,
          onDone: _onClosed,
          onError: (_) => _onClosed(),
          cancelOnError: false,
        );
    _stderrSub = _process.stderr.listen(
      (_) {},
      onError: (_) {},
      cancelOnError: false,
    );
    unawaited(_process.exitCode.then((_) => _onClosed()));
  }

  final String directory;
  final Process _process;
  late final StreamSubscription<String> _stdoutSub;
  late final StreamSubscription<List<int>> _stderrSub;
  final Queue<String> _lines = Queue<String>();
  Completer<String?>? _lineWaiter;
  bool _closed = false;

  bool get isClosed => _closed;

  static Future<_MppParserWorker> start(LocalMppRuntime runtime) async {
    final Process process;
    try {
      process = await runtime.startProcess('MppParser', const ['--worker']);
    } on ProcessException {
      throw const ProjectImportException('无法启动本地 MPP 解析器，请检查运行权限或重新安装。');
    }
    final worker = _MppParserWorker._(runtime.directory, process);
    try {
      final line = await worker._readLine(const Duration(seconds: 30));
      if (line == null) {
        final code = await process.exitCode.timeout(
          const Duration(seconds: 2),
          onTimeout: () => -1,
        );
        await worker.kill();
        if (code == 2) throw const _WorkerUnsupportedException();
        throw const _WorkerRestartRequired();
      }
      final handshake = jsonDecode(line);
      if (handshake is! Map || handshake['ready'] != true) {
        await worker.kill();
        throw const _WorkerUnsupportedException();
      }
      return worker;
    } on TimeoutException {
      await worker.kill();
      throw const ProjectImportException('本地 MPP 解析器启动超时，请重试。');
    } on FormatException {
      await worker.kill();
      throw const _WorkerUnsupportedException();
    }
  }

  Future<void> parse(String inputPath, String outputPath) async {
    if (_closed) throw const _WorkerRestartRequired();
    final payload = jsonEncode({
      'op': 'parse',
      'input': inputPath,
      'output': outputPath,
    });
    try {
      _process.stdin.writeln(payload);
      await _process.stdin.flush();
    } catch (_) {
      throw const _WorkerRestartRequired();
    }
    final String? line;
    try {
      line = await _readLine(const Duration(seconds: 90));
    } on TimeoutException {
      await kill();
      throw const ProjectImportException('本地 MPP 处理超时，请检查文件或尝试较小的项目。');
    }
    if (line == null) {
      throw const _WorkerRestartRequired();
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      throw const _WorkerRestartRequired();
    }
    if (decoded is! Map) {
      throw const _WorkerRestartRequired();
    }
    if (decoded['ok'] == true) return;
    final code = decoded['code'];
    if (code == 'MPP_RESOURCE_LIMIT') {
      await kill();
      throw const ProjectImportException('项目内容超过解析器内存限制，请缩小项目后重试。');
    }
    throw const ProjectImportException('无法解析 MPP 文件，文件可能已损坏、受密码保护或版本不受支持。');
  }

  void _onLine(String line) {
    final waiter = _lineWaiter;
    if (waiter != null && !waiter.isCompleted) {
      _lineWaiter = null;
      waiter.complete(line);
    } else {
      _lines.addLast(line);
    }
  }

  void _onClosed() {
    _closed = true;
    final waiter = _lineWaiter;
    if (waiter != null && !waiter.isCompleted) {
      _lineWaiter = null;
      waiter.complete(null);
    }
  }

  Future<String?> _readLine(Duration timeout) async {
    if (_lines.isNotEmpty) return _lines.removeFirst();
    if (_closed) return null;
    final waiter = Completer<String?>();
    _lineWaiter = waiter;
    try {
      return await waiter.future.timeout(timeout);
    } finally {
      if (identical(_lineWaiter, waiter)) {
        _lineWaiter = null;
      }
    }
  }

  Future<void> close() async {
    if (!_closed) {
      try {
        _process.stdin.writeln('{"op":"quit"}');
        await _process.stdin.flush();
        await _process.stdin.close();
        await _process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        _process.kill(ProcessSignal.sigkill);
      }
    }
    _onClosed();
    await _stdoutSub.cancel();
    await _stderrSub.cancel();
  }

  Future<void> kill() async {
    if (!_closed) {
      _process.kill(ProcessSignal.sigkill);
      try {
        await _process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    _onClosed();
    await _stdoutSub.cancel();
    await _stderrSub.cancel();
  }
}

class LocalMppRuntime {
  const LocalMppRuntime._(
    this.directory,
    this.java,
    this._baseClasspath,
    this.hasAppCds,
  );

  final String directory, java, _baseClasspath;
  final bool hasAppCds;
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
      final baseClasspath = await _buildSortedRelativeClasspath(candidate);
      final hasAppCds = await File(p.join(candidate, 'mpp-parser.jsa'))
          .exists();
      return LocalMppRuntime._(candidate, java, baseClasspath, hasAppCds);
    }
    throw const ProjectImportException(
      '本地 MPP 解析组件缺失，请安装包含解析器的桌面包；开发环境请运行 scripts/build-mpp-parser.sh。',
    );
  }

  static Future<String> _buildSortedRelativeClasspath(String candidate) async {
    final libDir = Directory(p.join(candidate, 'lib'));
    final entries = <String>['projectviewer-mpp-parser.jar'];
    if (await libDir.exists()) {
      final jars = <String>[];
      await for (final entity in libDir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.jar')) {
          jars.add(p.basename(entity.path));
        }
      }
      jars.sort();
      for (final jar in jars) {
        entries.add(p.join('lib', jar));
      }
    } else {
      entries.add(p.join('lib', '*'));
    }
    return entries.join(classpathSeparator);
  }

  Future<Process> startProcess(
    String entry,
    List<String> arguments, {
    String? extraJar,
  }) {
    final classpath = extraJar == null
        ? _baseClasspath
        : '$_baseClasspath$classpathSeparator$extraJar';
    return Process.start(
      java,
      [
        '-Xmx512m',
        '-Djava.awt.headless=true',
        '-Dfile.encoding=UTF-8',
        '-Dstdout.encoding=UTF-8',
        '-Dstderr.encoding=UTF-8',
        if (extraJar == null && hasAppCds) ...[
          '-Xshare:auto',
          '-XX:SharedArchiveFile=mpp-parser.jsa',
        ],
        '-cp',
        classpath,
        'com.projectviewer.parser.$entry',
        ...arguments,
      ],
      workingDirectory: directory,
      runInShell: false,
    );
  }

  Future<({int exitCode, String output, String diagnostics})> run(
    String entry,
    List<String> arguments, {
    String? extraJar,
  }) async {
    Process? process;
    try {
      process = await startProcess(entry, arguments, extraJar: extraJar);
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
