import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/mpp_resource_change.dart';
import '../models/mpp_task_change.dart';
import '../models/project.dart';
import 'mpp_bridge_io.dart';
import 'mpp_edit_session.dart';
import 'mpp_writer_settings.dart';
import 'project_importer.dart';

const _commitNoBackupCommand = 'commit-no-backup';
const _unconfirmedSave = MppWriteException('无法确认保存结果。请重新打开原文件检查；请勿直接重试。');

Future<MppEditSession> openMppForEdit(
  String path,
  Project project,
  String sha256, {
  required MppWriterConfiguration configuration,
}) async {
  if (!supportsMpp || p.extension(path).toLowerCase() != '.mpp') {
    throw const MppWriteException('仅桌面版的本地 MPP 文件支持写回。');
  }
  if (project.mppFileType != 14 ||
      project.tasks.any((task) => task.uid == null)) {
    throw const MppWriteException('仅支持使用 Project 2010 及更新格式的 MPP 文件。');
  }
  final writer = await _validateConfiguration(configuration);
  try {
    final source = File(p.normalize(p.absolute(path)));
    if (await FileSystemEntity.type(source.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const MppWriteException('仅支持写回普通本地文件，不支持符号链接。');
    }
    final runtime = await LocalMppRuntime.locate();
    await _run(runtime, 'MppFileCommit', ['probe', source.path]);
    await _run(runtime, 'MppTaskWriter', [
      'probe',
      source.path,
      writer.licensePath,
    ], extraJar: writer.jarPath);
    return _LocalMppEditSession(
      source,
      await source.resolveSymbolicLinks(),
      project.name,
      sha256,
      runtime,
      writer,
    );
  } on ProjectImportException catch (error) {
    throw MppWriteException(error.message);
  } on FileSystemException {
    throw const MppWriteException('无法访问原文件或写入组件，请检查文件权限。');
  }
}

Future<MppWriterConfiguration> _validateConfiguration(
  MppWriterConfiguration configuration,
) async {
  if (configuration.isEmpty) {
    throw const MppWriteException(
      '请在欢迎页设置中配置 Aspose.Tasks for Java 的 JAR 和有效许可证后重新打开项目。',
    );
  }
  try {
    return MppWriterConfiguration(
      jarPath: await validateMppWriterFile(
        configuration.jarPath,
        MppWriterFile.jar,
      ),
      licensePath: await validateMppWriterFile(
        configuration.licensePath,
        MppWriterFile.license,
      ),
    );
  } on MppWriterSettingsException catch (error) {
    throw MppWriteException('${error.message}请在欢迎页设置中检查写入配置，然后重新打开项目。');
  }
}

class _LocalMppEditSession extends MppEditSession {
  _LocalMppEditSession(
    this.source,
    this.resolvedPath,
    this.name,
    this._sha256,
    this.runtime,
    this._configuration,
  );

  final File source;
  final String resolvedPath, name;
  final LocalMppRuntime runtime;
  final MppWriterConfiguration _configuration;
  String _sha256;
  bool _saving = false, _needsReopen = false;

  @override
  Future<MppSaveResult> save(MppTaskChange change) =>
      _saveJson(change.toJson());

  @override
  Future<MppSaveResult> saveResource(MppResourceChange change) =>
      _saveJson(change.toJson());

  Future<MppSaveResult> _saveJson(Map<String, Object> change) async {
    if (_needsReopen) throw _unconfirmedSave;
    if (_saving) throw const MppWriteException('正在保存，请稍候。');
    _saving = true;
    var committing = false;
    Directory? work;
    try {
      if (await FileSystemEntity.type(source.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await source.resolveSymbolicLinks() != resolvedPath) {
        throw const MppWriteException('原文件已移动或替换，请重新打开项目。');
      }
      // Same volume as the original. The native helper restricts temporary
      // access before any project data is copied into the directory.
      final workspace = _responsePath(
        await _run(runtime, 'MppFileCommit', ['workspace', source.path]),
        'path',
      );
      if (!p.isAbsolute(workspace) ||
          !p.equals(p.dirname(workspace), source.parent.path) ||
          !p.basename(workspace).startsWith('.projectviewer-mpp-')) {
        throw const FormatException();
      }
      work = Directory(workspace);
      final snapshot = File(p.join(work.path, 'input.mpp'));
      final staged = File(p.join(work.path, 'staged.mpp'));
      final request = File(p.join(work.path, 'change.json'));
      final response = File(p.join(work.path, 'project.json'));
      if (await _snapshotAndFingerprint(source, snapshot) != _sha256) {
        throw const MppWriteException('原文件已在外部修改，未覆盖。请重新打开项目后再编辑。');
      }
      await request.writeAsString(jsonEncode(change), flush: true);
      final written = await _run(runtime, 'MppTaskWriter', [
        'prepare-verify',
        snapshot.path,
        request.path,
        staged.path,
        _configuration.licensePath,
        response.path,
      ], extraJar: _configuration.jarPath);
      final uid = _response(written)['uid'];
      if (uid is! int || uid <= 0) throw const FormatException();
      final stagedDigest = await _fingerprint(staged);
      if (await response.length() > maxMppJsonBytes) {
        throw const MppWriteException('校验结果过大，未覆盖原文件。');
      }
      final size = await staged.length();
      final updated = await compute(_decode, (
        await response.readAsString(),
        name,
      ));
      if (await source.resolveSymbolicLinks() != resolvedPath) {
        throw const MppWriteException('原文件已移动或替换，请重新打开项目。');
      }
      // Validate the exact bytes to be committed again while holding the file lock.
      committing = true;
      // Use a distinct command so an old component cannot create a backup on save.
      final committed = await _run(runtime, 'MppFileCommit', [
        _commitNoBackupCommand,
        source.path,
        staged.path,
        _sha256,
        stagedDigest,
      ]);
      if (_response(committed)['committed'] != true) {
        throw const FormatException();
      }
      // The verified project reflects the installed file only if its bytes match.
      try {
        if (await FileSystemEntity.type(source.path, followLinks: false) !=
                FileSystemEntityType.file ||
            await source.resolveSymbolicLinks() != resolvedPath ||
            await _fingerprint(source) != stagedDigest) {
          throw _unconfirmedSave;
        }
      } on MppWriteException {
        throw _unconfirmedSave;
      }
      _sha256 = stagedDigest;
      return MppSaveResult(project: updated, sizeBytes: size);
    } on ProjectImportException catch (error) {
      if (committing) {
        _needsReopen = true;
        throw _unconfirmedSave;
      }
      throw MppWriteException(error.message);
    } on MppWriteException catch (error) {
      if (identical(error, _unconfirmedSave)) _needsReopen = true;
      rethrow;
    } on FormatException {
      if (committing) {
        _needsReopen = true;
        throw _unconfirmedSave;
      }
      throw const MppWriteException('无法验证写入结果，未覆盖原文件。');
    } on FileSystemException {
      if (committing) {
        _needsReopen = true;
        throw _unconfirmedSave;
      }
      throw const MppWriteException('无法访问原文件或写入临时文件，请检查文件夹的权限和可用空间。');
    } finally {
      try {
        await work?.delete(recursive: true);
      } on FileSystemException {
        // Cleanup failure must not turn a committed save into a failure.
      } finally {
        _saving = false;
      }
    }
  }
}

Map<String, dynamic> _response(String output) {
  final value = jsonDecode(output);
  if (value is! Map<String, dynamic>) throw const FormatException();
  return value;
}

String _responsePath(String output, String field) {
  final path = _response(output)[field];
  if (path is! String || path.isEmpty) throw const FormatException();
  return path;
}

Project _decode((String, String) input) =>
    Project.fromMppJson(input.$1, input.$2);

Future<String> _snapshotAndFingerprint(File source, File snapshot) async {
  final input = await source.open();
  final digestSink = _DigestCollector();
  final hashSink = sha256.startChunkedConversion(digestSink);
  try {
    final output = await snapshot.open(mode: FileMode.writeOnly);
    try {
      var total = 0;
      while (true) {
        final bytes = await input.read(256 * 1024);
        if (bytes.isEmpty) break;
        total += bytes.length;
        if (total > maxMppBytes) {
          throw const MppWriteException('项目文件超过 200 MB，无法保存。');
        }
        hashSink.add(bytes);
        await output.writeFrom(bytes);
      }
      if (total == 0) {
        throw const MppWriteException('项目文件为空，无法保存。');
      }
      await output.flush();
    } finally {
      await output.close();
    }
  } finally {
    await input.close();
    hashSink.close();
  }
  return digestSink.value.toString();
}

class _DigestCollector implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest digest) => value = digest;

  @override
  void close() {}
}

Future<String> _fingerprint(File file) async {
  final size = await file.length();
  if (size == 0 || size > maxMppBytes) {
    throw const MppWriteException('待校验的 MPP 文件为空或超过 200 MB，未覆盖原文件。');
  }
  final digest = await sha256.bind(file.openRead(0, size)).first;
  return digest.toString();
}

Future<String> _run(
  LocalMppRuntime runtime,
  String entry,
  List<String> arguments, {
  String? extraJar,
}) async {
  final result = await runtime.run(entry, arguments, extraJar: extraJar);
  if (result.exitCode == 0) return result.output;
  final code = RegExp(r'\bMPP_(?:WRITE_[A-Z_]+|RESOURCE_LIMIT)\b')
      .allMatches(result.diagnostics)
      .lastOrNull
      ?.group(0);
  if (entry == 'MppFileCommit' &&
      arguments.first == _commitNoBackupCommand &&
      code == null) {
    throw _unconfirmedSave;
  }
  throw MppWriteException(switch (code) {
    'MPP_WRITE_SDK' =>
      '无法加载 MPP 写入组件，请在欢迎页设置中检查 Aspose.Tasks for Java 的 JAR 版本与路径。',
    'MPP_WRITE_LICENSE' => 'MPP 写入需要有效的 Aspose.Tasks for Java 许可证，请在欢迎页设置中检查。',
    'MPP_WRITE_UNSUPPORTED' => '此 MPP 版本或文件包含的外部项目不支持写回。',
    'MPP_WRITE_PROTECTED' => '受密码或写保护的 MPP 文件不能写回。',
    'MPP_WRITE_DELETE_BLOCKED' => '不能删除汇总任务、含子任务的任务或仍被后继任务引用的任务。',
    'MPP_WRITE_TASK' => '找不到目标任务或该任务不能编辑，请重新打开项目。',
    'MPP_WRITE_PARENT' => '无法将任务移到所选位置，请选择有效的汇总任务。未覆盖原文件。',
    'MPP_WRITE_RESOURCES' => '资源不存在或名称重复，请检查所选资源。未覆盖原文件。',
    'MPP_WRITE_RESOURCE_HISTORY' => '不能删除含已有工时、成本、基线或分时记录的资源。未覆盖原文件。',
    'MPP_WRITE_PREDECESSORS' => '前置任务或延迟设置无效，无法保存。未覆盖原文件。',
    'MPP_WRITE_CYCLE' => '前置关系和汇总层级会形成循环，请调整前置任务或所属汇总任务。未覆盖原文件。',
    'MPP_WRITE_INVALID' => '任务字段不符合 MPP 的日期、进度或文本限制。',
    'MPP_WRITE_CONFLICT' => '原文件已在外部修改，未覆盖。请重新打开项目后再编辑。',
    'MPP_WRITE_LOCKED' => '原文件可能正在被其他程序使用，请关闭该文件后重试。',
    'MPP_WRITE_PERMISSIONS' => '原文件或文件夹不可写，请检查权限。',
    'MPP_WRITE_VERIFY_READ' => '无法回读待保存的 MPP 文件，未覆盖原文件。',
    'MPP_WRITE_VERIFY_PROJECT' => '项目级数据未通过回读校验，未覆盖原文件。',
    'MPP_WRITE_VERIFY_TASK' => '任务数据未通过回读校验，未覆盖原文件。',
    'MPP_WRITE_VERIFY_DEPENDENCY' => '任务依赖关系未通过回读校验，未覆盖原文件。',
    'MPP_WRITE_VERIFY_CALENDAR' => '日历数据未通过回读校验，未覆盖原文件。',
    'MPP_WRITE_VERIFY_RESOURCE' => '资源数据未通过回读校验，未覆盖原文件。',
    'MPP_WRITE_VERIFY_ASSIGNMENT' => '资源分配未通过回读校验，未覆盖原文件。',
    'MPP_WRITE_VERIFY' => '回读未能确认任务修改或项目数据完整，未覆盖原文件。',
    'MPP_WRITE_COMMIT' => '无法原子替换原文件。请检查目录权限、文件占用及文件系统。',
    'MPP_RESOURCE_LIMIT' => '项目超过本地处理限制，无法保存。',
    _ => 'MPP 写入失败，未覆盖原文件。',
  });
}
