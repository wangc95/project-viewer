import 'dart:io';

import 'package:path/path.dart' as p;

import 'update_models.dart';

/// Native macOS steps for updating a `.app` bundle from a release `.dmg`.
///
/// Every command is invoked with an argument list rather than a shell string,
/// so mounted paths and application names cannot inject commands.
class MacosUpdateTools {
  MacosUpdateTools({
    String? executable,
    this.mountTimeout = const Duration(minutes: 2),
  }) : _executable = executable ?? Platform.resolvedExecutable;

  final String _executable;
  final Duration mountTimeout;

  static const _hdiutil = '/usr/bin/hdiutil';

  /// The `.app` directory containing this process. A macOS bundle stores its
  /// executable at `<name>.app/Contents/MacOS/<name>`, so three levels up.
  Directory get bundle => File(_executable).parent.parent.parent;

  /// True when this user may replace the bundle without administrator rights,
  /// so no authorization prompt is needed and a failed swap can be rolled back
  /// immediately.
  ///
  /// `test -w` is authoritative: it honours ownership, supplementary groups and
  /// ACLs, which cannot be reproduced from the mode bits alone.
  Future<bool> get isUserWritable async {
    final result = await Process.run('/bin/test', [
      '-w',
      bundle.parent.path,
    ], runInShell: false);
    return result.exitCode == 0;
  }

  /// Mount the image read-only at a private mount point. Callers must always
  /// detach through [withMountedDmg].
  Future<Directory> _attach(File dmg, Directory work) async {
    final mountPoint = Directory(p.join(work.path, 'mnt'));
    await mountPoint.create();
    final result = await Process.run(_hdiutil, [
      'attach',
      '-nobrowse',
      '-readonly',
      '-noautoopen',
      '-noverify',
      '-mountpoint',
      mountPoint.path,
      dmg.path,
    ], runInShell: false).timeout(mountTimeout);
    if (result.exitCode != 0) {
      throw const UpdateException('无法挂载 macOS 更新映像，文件可能已损坏。');
    }
    return mountPoint;
  }

  Future<void> _detach(Directory mountPoint) async {
    if (!await mountPoint.exists()) return;
    try {
      // Best effort: a still-busy volume must not lose update state.
      await Process.run(_hdiutil, [
        'detach',
        mountPoint.path,
        '-force',
      ], runInShell: false).timeout(const Duration(seconds: 30));
    } catch (_) {
      // The mount point disappears with its parent directory cleanup.
    }
  }

  /// Copy the single `.app` out of the mounted image into [destination].
  ///
  /// `ditto` preserves the bundle's symlinks and extended attributes; a plain
  /// recursive copy would break the framework layout Xcode produced.
  Future<Directory> copyBundleFromMount(
    Directory mountPoint,
    Directory destination,
  ) async {
    final entries = await mountPoint.list(followLinks: false).toList();
    final apps = entries.where((entry) => entry.path.endsWith('.app')).toList();
    if (apps.length != 1) {
      throw const UpdateException('macOS 更新映像中未找到唯一的应用程序。');
    }
    if (await FileSystemEntity.type(apps.single.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const UpdateException('macOS 更新映像中的应用不是目录。');
    }
    if (await FileSystemEntity.type(destination.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const UpdateException('更新暂存路径已被占用。');
    }
    final result = await Process.run('/usr/bin/ditto', [
      apps.single.path,
      destination.path,
    ], runInShell: false);
    if (result.exitCode != 0) {
      throw const UpdateException('无法复制 macOS 更新应用，请检查磁盘空间。');
    }
    return destination;
  }

  /// Reject bundles macOS would refuse to launch. Releases are ad-hoc signed,
  /// so the signature must still verify and keep the same bundle identifier.
  Future<void> verifyBundle(Directory app) async {
    final verify = await Process.run('/usr/bin/codesign', [
      '--verify',
      '--deep',
      '--strict',
      app.path,
    ], runInShell: false);
    if (verify.exitCode != 0) {
      throw const UpdateException('更新应用的代码签名无效，已拒绝安装。');
    }
    final expected = await _identifier(bundle.path);
    final actual = await _identifier(app.path);
    if (expected == null || actual != expected) {
      throw const UpdateException('更新应用的标识与当前应用不一致，已拒绝安装。');
    }
    // The bundled Java runtime is CPU specific; a wrong-architecture update
    // would install successfully but break MPP parsing.
    final arch = await Process.run('/usr/bin/lipo', [
      '-archs',
      p.join(
        app.path,
        'Contents',
        'Resources',
        'parser',
        'runtime',
        'bin',
        'java',
      ),
    ], runInShell: false);
    if (arch.exitCode != 0 || '${arch.stdout}'.trim().isEmpty) {
      throw const UpdateException('更新包缺少可用的内置解析器运行时。');
    }
  }

  Future<String?> _identifier(String appPath) async {
    final result = await Process.run('/usr/bin/codesign', [
      '-d',
      '--verbose=2',
      appPath,
    ], runInShell: false);
    // codesign reports diagnostics on stderr.
    final report = '${result.stdout}${result.stderr}';
    return RegExp(r'Identifier=(\S+)').firstMatch(report)?.group(1);
  }

  /// Runs [body] with the image mounted, detaching it in every outcome.
  ///
  /// [body] copies the bundle into its own destination; only the mount point is
  /// removed here, so a bundle staged by the caller survives.
  Future<T> withMountedDmg<T>(
    File dmg,
    Future<T> Function(Directory mountPoint) body,
  ) async {
    final work = await Directory.systemTemp.createTemp('projectviewer-mnt-');
    // The mount point is only a placeholder directory, never user data.
    await Process.run('/bin/chmod', ['-R', '700', work.path], runInShell: false);
    try {
      final mountPoint = await _attach(dmg, work);
      try {
        return await body(mountPoint);
      } finally {
        await _detach(mountPoint);
      }
    } finally {
      try {
        if (await work.exists()) await work.delete(recursive: true);
      } on FileSystemException {
        // A busy volume leaves an empty placeholder behind; harmless.
      }
    }
  }
}
