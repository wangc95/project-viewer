import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'update_archive.dart';
import 'update_install_helpers.dart';
import 'update_macos.dart';
import 'update_models.dart';

UpdateBackend createUpdateBackend() => IoUpdateBackend();

/// Desktop update transport and independent installation handoff. Optional
/// dependencies permit tests to use a fake executable, support directory and
/// shutdown callback without ever replacing or exiting the test runner.
class IoUpdateBackend implements UpdateBackend {
  IoUpdateBackend({
    http.Client? client,
    String? executable,
    Future<Directory> Function()? supportDirectory,
    Future<void> Function()? shutdown,
    int? parentPid,
    this.downloadTimeout = const Duration(minutes: 15),
    this.helperTimeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _executable = executable ?? Platform.resolvedExecutable,
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _shutdown = shutdown ?? _exitApplication,
       _parentPid = parentPid ?? pid;

  final http.Client _client;
  final String _executable;
  final Future<Directory> Function() _supportDirectory;
  final Future<void> Function() _shutdown;
  final int _parentPid;
  final Duration downloadTimeout;
  final Duration helperTimeout;
  bool _disposed = false;
  bool _busy = false;

  static Future<void> _exitApplication() async {
    // Use the same native close path as the title-bar button. Both runners
    // persist window geometry there before closing the final application window.
    await const MethodChannel('projectviewer/window')
        .invokeMethod<void>('close');
  }

  @override
  bool get supported => Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  @override
  Future<String> currentVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  @override
  Future<String?> macosArchitecture() async {
    if (!Platform.isMacOS) return null;
    final result = await Process.run('/usr/bin/uname', ['-m']);
    if (result.exitCode != 0) return null;
    final arch = '${result.stdout}'.trim();
    // Report the values the release assets use: arm64 and x86_64.
    return arch == 'arm64' || arch == 'x86_64' ? arch : null;
  }

  @override
  Future<UpdateTarget> target() async {
    if (!supported) return UpdateTarget.unsupported;
    final executable = File(_executable);
    if (Platform.isMacOS) {
      return _macosTarget(executable);
    }
    if (p.basename(executable.path) !=
        (Platform.isWindows ? 'projectviewer.exe' : 'projectviewer')) {
      return UpdateTarget.unsupported;
    }
    if (Platform.isLinux) {
      final architecture = await Process.run('/bin/uname', ['-m']);
      if (architecture.exitCode != 0 ||
          '${architecture.stdout}'.trim() != 'x86_64') {
        return UpdateTarget.unsupported;
      }
      final resolved = await executable.resolveSymbolicLinks();
      if (p.dirname(resolved) == '/opt/projectviewer' &&
          await File('/usr/bin/dpkg-query').exists()) {
        final installed = await Process.run('/usr/bin/dpkg-query', [
          '-W',
          '-f=\${Status}',
          'projectviewer',
        ]);
        if (installed.exitCode == 0 &&
            '${installed.stdout}'.trim() == 'install ok installed') {
          return UpdateTarget.linuxDeb;
        }
      }
      // System installations must never silently fall back to portable swapping.
      if (resolved.startsWith('/opt/') || resolved.startsWith('/usr/')) {
        return UpdateTarget.unsupported;
      }
      return UpdateTarget.linuxPortable;
    }
    final architecture =
        Platform.environment['PROCESSOR_ARCHITEW6432'] ??
        Platform.environment['PROCESSOR_ARCHITECTURE'] ??
        '';
    if (architecture.toUpperCase() != 'AMD64') return UpdateTarget.unsupported;
    final root = executable.parent;
    return await File(p.join(root.path, 'unins000.exe')).exists()
        ? UpdateTarget.windowsInstaller
        : UpdateTarget.windowsPortable;
  }

  /// A macOS install is updatable only when the bundle keeps the release name
  /// and layout, and only for the two shipped CPU architectures. System paths
  /// outside /Applications and writable locations use different privilege
  /// paths but the same signed asset.
  Future<UpdateTarget> _macosTarget(File executable) async {
    if (await macosArchitecture() == null) return UpdateTarget.unsupported;
    // Contents/MacOS/<exe> -> the .app directory.
    final app = executable.parent.parent.parent;
    if (p.basename(app.path) != 'ProjectViewer.app') {
      return UpdateTarget.unsupported;
    }
    // Refuse bundles moved into system-owned trees: replacing those would
    // shadow a package-managed install the user cannot see.
    final resolved = await app.resolveSymbolicLinks();
    if (!resolved.endsWith('/ProjectViewer.app')) {
      return UpdateTarget.unsupported;
    }
    if (resolved.startsWith('/System/') || resolved.startsWith('/usr/')) {
      return UpdateTarget.unsupported;
    }
    final tools = _macos(executable.path);
    return await tools.isUserWritable
        ? UpdateTarget.macosPortable
        : UpdateTarget.macosApplications;
  }

  MacosUpdateTools _macos(String executablePath) =>
      MacosUpdateTools(executable: executablePath);

  /// Stage the signed bundle from the downloaded image and hand off to the
  /// helper, which swaps it after this process exits.
  Future<void> _installMacos(
    UpdateRelease release,
    File dmg,
    Directory work,
    void Function() onInstalling,
  ) async {
    final tools = _macos(_executable);
    final app = tools.bundle;
    // A symlinked bundle cannot be swapped atomically and would leave the
    // updated copy somewhere the user does not see.
    if (await app.resolveSymbolicLinks() !=
        p.normalize(p.absolute(app.path))) {
      throw const UpdateException('应用安装路径包含符号链接，请使用真实目录手动安装更新。');
    }
    final staged = Directory(p.join(work.path, 'stage'));
    await tools.withMountedDmg(dmg, (mountPoint) async {
      await tools.copyBundleFromMount(mountPoint, staged);
    });
    await tools.verifyBundle(staged);
    // The verified bundle is staged inside the private work directory, which is
    // writable by this user. A privileged install copies it into place under
    // /Applications, where only the helper can write; an unprivileged install
    // renames it to a sibling of the target so the swap stays atomic.
    final privileged = release.target == UpdateTarget.macosApplications;
    final candidate = privileged
        ? staged
        : Directory(
            p.join(
              app.parent.path,
              '.projectviewer-update-${p.basename(work.path)}.app',
            ),
          );
    if (!privileged) {
      if (await candidate.exists()) await candidate.delete(recursive: true);
      final move = await Process.run('/bin/mv', [
        staged.path,
        candidate.path,
      ], runInShell: false);
      if (move.exitCode != 0) {
        throw const UpdateException('无法暂存更新应用，请检查磁盘空间。');
      }
    }
    // Backups live beside the private work directory for both modes, so a
    // privileged failure never needs a second authorization prompt to restore.
    final backup = Directory(p.join(work.path, 'backup.app'));
    _ensureActive();
    final helper = File(p.join(work.path, 'install.sh'));
    await helper.writeAsString(macosUpdateHelper, flush: true);
    await _chmod(helper.path, '700');
    final mode = release.target == UpdateTarget.macosApplications
        ? 'privileged'
        : 'portable';
    final child = await Process.start(
      '/bin/bash',
      [
        helper.path,
        mode,
        '$_parentPid',
        work.path,
        app.path,
        candidate.path,
        backup.path,
      ],
      mode: ProcessStartMode.detached,
      workingDirectory: work.path,
    );
    await File(
      p.join(work.path, 'helper-pid'),
    ).writeAsString('${child.pid}', flush: true);
    final deadline = DateTime.now().add(helperTimeout);
    while (!await File(p.join(work.path, 'ready')).exists()) {
      _ensureActive();
      final failure = File(p.join(work.path, 'result.txt'));
      if (await failure.exists()) {
        throw UpdateException((await failure.readAsString()).trim());
      }
      if (DateTime.now().isAfter(deadline)) {
        throw const UpdateException('安装助手未能准备就绪，应用将保持打开。请手动安装或重试。');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _ensureActive();
    onInstalling();
    await File(
      p.join(work.path, 'commit'),
    ).writeAsString('commit', flush: true);
    await _shutdown();
  }

  Future<Directory> _updatesDirectory() async {
    final directory = Directory(
      p.join((await _supportDirectory()).path, 'updates'),
    );
    await directory.create(recursive: true);
    if (!Platform.isWindows) await _chmod(directory.path, '700');
    return directory;
  }

  @override
  Future<String?> takeInstallResult() async {
    if (!supported) return null;
    final directory = await _updatesDirectory();
    final results = <File>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is Directory) {
        final result = File(p.join(entry.path, 'result.txt'));
        if (await result.exists()) results.add(result);
      }
    }
    results.sort((a, b) => a.path.compareTo(b.path));
    final messages = <String>[];
    for (final result in results) {
      if (await result.length() > 64 * 1024) continue;
      final message = (await result.readAsString()).trim();
      if (message.isNotEmpty) {
        messages.add('$message\n更新日志：${result.parent.path}');
      }
      await result.rename(p.join(result.parent.path, 'result-read.txt'));
    }
    return messages.isEmpty ? null : messages.join('\n');
  }

  @override
  Future<void> downloadAndInstall(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) async {
    if (_disposed || _busy) throw const UpdateException('更新已取消或正在进行。');
    if (!supported || release.target != await target()) {
      throw const UpdateException('此安装位置或系统架构不支持应用内更新，请手动下载安装。');
    }
    _validateRelease(release);
    _busy = true;
    Directory? work;
    bool handedOff = false;
    try {
      final base = await _updatesDirectory();
      work = await base.createTemp('${DateTime.now().millisecondsSinceEpoch}-');
      if (!Platform.isWindows) await _chmod(work.path, '700');
      final checksum = File(p.join(work.path, 'checksums.txt'));
      await _download(release.checksumAsset, checksum, maxBytes: 1024 * 1024);
      final expected = parseUpdateChecksum(
        await checksum.readAsString(),
        release.asset.name,
      );
      final payload = File(p.join(work.path, release.asset.name));
      onProgress(0);
      await _download(
        release.asset,
        payload,
        maxBytes: 1024 * 1024 * 1024,
        onProgress: onProgress,
      );
      final actual = (await sha256.bind(payload.openRead()).first).toString();
      if (actual != expected) {
        throw const UpdateException('更新文件 SHA256 校验失败，已拒绝安装。请重新下载。');
      }
      _ensureActive();
      if (Platform.isMacOS) {
        await _installMacos(release, payload, work, onInstalling);
        handedOff = true;
        return;
      }
      final app = File(_executable).parent;
      if (await app.resolveSymbolicLinks() !=
          p.normalize(p.absolute(app.path))) {
        throw const UpdateException('应用安装路径包含符号链接，请使用真实目录手动安装更新。');
      }
      final token = p.basename(work.path);
      final candidate = Directory(
        p.join(app.parent.path, '.projectviewer-update-$token'),
      );
      final portableBackup = Directory(
        p.join(app.parent.path, '.projectviewer-backup-$token'),
      );
      final portable =
          release.target == UpdateTarget.linuxPortable ||
          release.target == UpdateTarget.windowsPortable;
      final backup = portable
          ? portableBackup
          : Directory(p.join(work.path, 'backup'));
      File? rollback;
      if (portable) {
        final staged = await extractUpdateBundle(
          payload,
          Directory(p.join(work.path, 'stage')),
          windows: Platform.isWindows,
        );
        await copyUpdateTree(staged, candidate);
        await validateUpdateBundle(candidate, windows: Platform.isWindows);
      } else if (release.target == UpdateTarget.linuxDeb) {
        rollback = await _prepareDebRollback(app, work);
        final check = await Process.run('/usr/bin/dpkg-deb', [
          '-f',
          payload.path,
          'Package',
          'Architecture',
          'Version',
        ]);
        if (check.exitCode != 0 ||
            !'${check.stdout}'.contains('Package: projectviewer') ||
            !'${check.stdout}'.contains('Architecture: amd64') ||
            !'${check.stdout}'.contains('Version: ${release.version}\n')) {
          throw const UpdateException('Debian 更新包的名称、版本或架构不匹配。');
        }
      } else {
        // Read-only snapshot before invoking UAC. It includes user-created files
        // in the installation directory and remains available after failures.
        await copyUpdateTree(app, backup);
      }
      _ensureActive();
      final helper = File(
        p.join(work.path, Platform.isWindows ? 'install.ps1' : 'install.sh'),
      );
      await helper.writeAsString(
        Platform.isWindows ? '\ufeff$windowsUpdateHelper' : linuxUpdateHelper,
        flush: true,
      );
      final arguments = <String>[];
      late String command;
      if (Platform.isWindows) {
        final config = File(p.join(work.path, 'config.json'));
        await config.writeAsString(
          jsonEncode({
            'mode': portable ? 'portable' : 'setup',
            'parent': _parentPid,
            'work': work.path,
            'app': app.path,
            'candidate': candidate.path,
            'backup': backup.path,
            'payload': payload.path,
            'failed': p.join(app.parent.path, '.projectviewer-failed-$token'),
          }),
          flush: true,
        );
        await File(p.join(work.path, 'restore.ps1'))
            .writeAsString(windowsRestoreHelper, flush: true);
        command = p.join(
          Platform.environment['SystemRoot'] ?? r'C:\Windows',
          'System32',
          'WindowsPowerShell',
          'v1.0',
          'powershell.exe',
        );
        arguments.addAll([
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          helper.path,
          '-Config',
          config.path,
        ]);
      } else {
        await File(p.join(work.path, 'deb-install.sh'))
            .writeAsString(linuxDebInstallHelper, flush: true);
        command = '/bin/bash';
        arguments.addAll([
          helper.path,
          portable ? 'portable' : 'deb',
          '$_parentPid',
          work.path,
          app.path,
          candidate.path,
          backup.path,
          payload.path,
          rollback?.path ?? '',
        ]);
      }
      final child = await Process.start(
        command,
        arguments,
        mode: ProcessStartMode.detached,
        workingDirectory: work.path,
      );
      await File(p.join(work.path, 'helper-pid'))
          .writeAsString('${child.pid}', flush: true);
      final deadline = DateTime.now().add(helperTimeout);
      while (!await File(p.join(work.path, 'ready')).exists()) {
        _ensureActive();
        final failure = File(p.join(work.path, 'result.txt'));
        if (await failure.exists()) {
          throw UpdateException((await failure.readAsString()).trim());
        }
        if (DateTime.now().isAfter(deadline)) {
          throw const UpdateException('安装助手未能准备就绪，应用将保持打开。请手动安装或重试。');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      _ensureActive();
      // No quit request is sent until helper validation has acknowledged ready.
      onInstalling();
      await File(p.join(work.path, 'commit'))
          .writeAsString('commit', flush: true);
      await _shutdown();
      handedOff = true;
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('更新下载超时，应用未退出。请检查网络后重试。');
    } on SocketException {
      throw const UpdateException('无法连接更新下载服务器，请检查网络后重试。');
    } on FileSystemException {
      throw UpdateException(
        '无法写入更新或备份文件，请检查磁盘空间和目录权限。${work == null ? '' : '\n更新目录：${work.path}'}',
      );
    } on ProcessException {
      throw const UpdateException('无法启动安装助手或系统安装工具，应用将保持打开。');
    } catch (_) {
      throw const UpdateException('更新准备失败，应用将保持打开。请重试或手动下载安装。');
    } finally {
      if (work != null && !handedOff) {
        await File(p.join(work.path, 'cancel'))
            .writeAsString('cancel', flush: true);
      }
      _busy = false;
    }
  }

  Future<File> _prepareDebRollback(Directory app, Directory work) async {
    final metadata = await Process.run('/usr/bin/dpkg-query', [
      '-W',
      '-f=\${Version}\n\${Architecture}\n\${Depends}',
      'projectviewer',
    ]);
    final fields = '${metadata.stdout}'.split('\n');
    if (metadata.exitCode != 0 || fields.length < 3 || fields[1] != 'amd64') {
      throw const UpdateException('无法读取已安装 Debian 软件包以创建回滚备份。');
    }
    final root = Directory(p.join(work.path, 'rollback-package'));
    await root.create();
    await Directory(p.join(root.path, 'opt')).create();
    await copyUpdateTree(
      app,
      Directory(p.join(root.path, 'opt', 'projectviewer')),
    );
    // Include the launch integration files owned by this package. Refuse links
    // so a local modification cannot make the backup traverse another tree.
    for (final path in [
      '/usr/bin/projectviewer',
      '/usr/share/applications/com.projectviewer.projectviewer.desktop',
      '/usr/share/mime/packages/com.projectviewer.projectviewer.xml',
      '/usr/share/icons/hicolor/512x512/apps/projectviewer.png',
      '/usr/share/doc/projectviewer/copyright',
    ]) {
      final file = File(path);
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.file) {
        final target = File(p.join(root.path, path.substring(1)));
        await target.parent.create(recursive: true);
        await file.copy(target.path);
      }
    }
    final control = File(p.join(root.path, 'DEBIAN', 'control'));
    await control.parent.create();
    await control.writeAsString(
      'Package: projectviewer\nVersion: ${fields[0]}\nArchitecture: amd64\nMaintainer: ProjectViewer\nDescription: ProjectViewer updater rollback backup\n${fields[2].isEmpty ? '' : 'Depends: ${fields[2]}\n'}',
      flush: true,
    );
    final rollback = File(p.join(work.path, 'rollback.deb'));
    final result = await Process.run('/usr/bin/dpkg-deb', [
      '--root-owner-group',
      '--build',
      root.path,
      rollback.path,
    ]);
    if (result.exitCode != 0) {
      throw const UpdateException('无法创建 Debian 回滚软件包，已取消更新。');
    }
    return rollback;
  }

  Future<void> _download(
    UpdateAsset asset,
    File output, {
    required int maxBytes,
    void Function(double?)? onProgress,
  }) async {
    if (asset.size <= 0 || asset.size > maxBytes) {
      throw const UpdateException('更新文件大小无效或超过限制。');
    }
    final deadline = DateTime.now().add(downloadTimeout);
    Duration remaining() {
      final value = deadline.difference(DateTime.now());
      if (value <= Duration.zero) throw TimeoutException('Download deadline');
      return value;
    }

    var uri = Uri.parse('https://gh-proxy.org/${asset.url}');
    http.StreamedResponse? response;
    for (var redirects = 0; redirects <= 5; redirects++) {
      validateUpdateUrl(uri, redirect: redirects > 0, allowProxy: true);
      final request = http.Request('GET', uri)..followRedirects = false;
      response = await _client.send(request).timeout(remaining());
      if (![301, 302, 303, 307, 308].contains(response.statusCode)) break;
      final location = response.headers['location'];
      if (location == null || redirects == 5) {
        throw const UpdateException('更新下载重定向无效。');
      }
      // Do not consume an untrusted redirect body without a byte bound.
      final subscription = response.stream.listen((_) {});
      await subscription.cancel();
      uri = uri.resolve(location);
      response = null;
    }
    if (response == null || response.statusCode != 200) {
      throw const UpdateException('更新下载失败，请稍后重试。');
    }
    if (response.contentLength != null &&
        response.contentLength != asset.size) {
      throw const UpdateException('更新下载文件长度与发布信息不一致。');
    }
    var received = 0;
    final sink = output.openWrite(mode: FileMode.writeOnly);
    try {
      final iterator = StreamIterator(response.stream);
      try {
        while (await iterator.moveNext().timeout(
          remaining() < const Duration(seconds: 45)
              ? remaining()
              : const Duration(seconds: 45),
        )) {
          _ensureActive();
          final chunk = iterator.current;
          received += chunk.length;
          if (received > asset.size || received > maxBytes) {
            throw const UpdateException('更新文件超过声明大小，已停止下载。');
          }
          sink.add(chunk);
          await sink.flush();
          onProgress?.call(received / asset.size);
        }
      } finally {
        await iterator.cancel();
      }
    } finally {
      await sink.close();
    }
    if (received != asset.size) throw const UpdateException('更新文件下载不完整，请重新下载。');
  }

  void _ensureActive() {
    if (_disposed) throw const UpdateException('更新已取消。');
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close();
  }
}

void _validateRelease(UpdateRelease release) {
  if (!RegExp(r'^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$')
      .hasMatch(release.version)) {
    throw const UpdateException('更新版本号无效。');
  }
  // Both macOS targets consume the same architecture-specific disk image, so
  // the architecture is read back from the asset the release selected.
  String? macosArch;
  if (release.target == UpdateTarget.macosPortable ||
      release.target == UpdateTarget.macosApplications) {
    macosArch = RegExp(
      r'^ProjectViewer-[0-9A-Za-z.+-]+-macos-(arm64|x64)\.dmg$',
    ).firstMatch(release.asset.name)?.group(1);
    if (macosArch == null) {
      throw const UpdateException('macOS 更新包名称无效。');
    }
  }
  final expected = switch (release.target) {
    UpdateTarget.linuxDeb => 'projectviewer_${release.version}_amd64.deb',
    UpdateTarget.linuxPortable =>
      'ProjectViewer-${release.version}-linux-x64.tar.gz',
    UpdateTarget.windowsInstaller =>
      'ProjectViewer-${release.version}-windows-x64-setup.exe',
    UpdateTarget.windowsPortable =>
      'ProjectViewer-${release.version}-windows-x64-portable.zip',
    UpdateTarget.macosPortable || UpdateTarget.macosApplications =>
      'ProjectViewer-${release.version}-macos-$macosArch.dmg',
    UpdateTarget.unsupported => '',
  };
  final checksum = switch (release.target) {
    UpdateTarget.linuxDeb || UpdateTarget.linuxPortable => 'SHA256SUMS',
    UpdateTarget.windowsInstaller || UpdateTarget.windowsPortable =>
      'SHA256SUMS-windows-x64.txt',
    UpdateTarget.macosPortable || UpdateTarget.macosApplications =>
      'SHA256SUMS-macos-$macosArch.txt',
    UpdateTarget.unsupported => '',
  };
  if (expected.isEmpty ||
      release.asset.name != expected ||
      release.checksumAsset.name != checksum) {
    throw const UpdateException('更新文件名称与目标平台不匹配。');
  }
  for (final asset in [release.asset, release.checksumAsset]) {
    validateUpdateUrl(asset.url);
    if (!asset.url.path.endsWith('/${asset.name}')) {
      throw const UpdateException('更新资源 URL 与文件名不匹配。');
    }
  }
}

void validateUpdateUrl(
  Uri uri, {
  bool redirect = false,
  bool allowProxy = false,
}) {
  final validGitHub =
      uri.host == 'github.com' &&
      RegExp(r'^/wangc95/project-viewer/releases/download/[^/]+/[^/]+$')
          .hasMatch(uri.path);
  final validProxy =
      allowProxy &&
      uri.host == 'gh-proxy.org' &&
      RegExp(
        r'^/https://github.com/wangc95/project-viewer/releases/download/[^/]+/[^/]+$',
      ).hasMatch(uri.path);
  final validCdn =
      redirect &&
      [
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
        'github-releases.githubusercontent.com',
      ].contains(uri.host);
  if (uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      uri.fragment.isNotEmpty ||
      (!validGitHub && !validProxy && !validCdn)) {
    throw const UpdateException('更新下载仅允许此项目的 HTTPS GitHub 发布资源或指定代理。');
  }
}

String parseUpdateChecksum(String text, String assetName) {
  final matches = <String>[];
  for (final line in const LineSplitter().convert(text)) {
    final match = RegExp(r'^([a-fA-F0-9]{64}) [ *](.+)$').firstMatch(line);
    if (match != null && match.group(2) == assetName) {
      matches.add(match.group(1)!.toLowerCase());
    }
  }
  if (matches.length != 1) throw const UpdateException('校验清单缺少此更新文件，或存在重复记录。');
  return matches.single;
}

Future<void> _chmod(String path, String mode) async {
  // BSD chmod (macOS) rejects the GNU `--` end-of-options marker.
  final result = await Process.run('/bin/chmod', [
    mode,
    if (!Platform.isMacOS) '--',
    path,
  ], runInShell: false);
  if (result.exitCode != 0) throw const UpdateException('无法设置更新目录权限。');
}
