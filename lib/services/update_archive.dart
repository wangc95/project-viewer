import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'update_models.dart';

const _maxExpandedBytes = 3 * 1024 * 1024 * 1024;
const _maxEntryBytes = 512 * 1024 * 1024;

/// Validate names before creating anything. Treat Windows aliases as unsafe on
/// every platform so an archive cannot change meaning when moved to Windows.
String safeUpdatePath(String name) {
  final trimmed = name.endsWith('/')
      ? name.substring(0, name.length - 1)
      : name;
  final parts = trimmed.split('/');
  if (trimmed.isEmpty ||
      trimmed.length > 1024 ||
      parts.any(
        (part) =>
            part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.endsWith('.') ||
            part.endsWith(' ') ||
            RegExp(r'[\x00-\x1f\x7f<>:"\\|?*]').hasMatch(part) ||
            RegExp(
              r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)',
              caseSensitive: false,
            ).hasMatch(part),
      )) {
    throw const UpdateException('更新包包含不安全的路径。');
  }
  return trimmed;
}

/// Extract only ordinary files, directories and safe relative Linux symlinks.
/// Link ancestors, cycles, duplicate aliases, devices and hard links are refused.
Future<Directory> extractUpdateBundle(
  File package,
  Directory destination, {
  required bool windows,
}) async {
  if (await FileSystemEntity.type(destination.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw const UpdateException('更新解压目录已被占用。');
  }
  await destination.create(); // Caller supplies a fresh, private directory.
  File? tar;
  InputFileStream? input;
  try {
    late Archive archive;
    late List<String> rawNames;
    if (windows) {
      input = InputFileStream(package.path);
      final decoder = ZipDecoder();
      archive = decoder.decodeBuffer(input);
      rawNames = decoder.directory.fileHeaders
          .map((entry) => entry.filename)
          .toList();
      for (final entry in decoder.directory.fileHeaders) {
        final kind = (entry.externalFileAttributes! >> 16) & 0xf000;
        if (kind != 0 && kind != 0x8000 && kind != 0x4000) {
          throw const UpdateException('Windows 更新包包含链接或特殊文件。');
        }
      }
    } else {
      tar = File(p.join(destination.parent.path, 'expanded.tar'));
      final sink = tar.openWrite(mode: FileMode.writeOnly);
      var size = 0;
      try {
        await for (final bytes in package.openRead().transform(gzip.decoder)) {
          size += bytes.length;
          if (size > _maxExpandedBytes) {
            throw const UpdateException('更新包解压后过大。');
          }
          sink.add(bytes);
          // Keep writes bounded rather than buffering the whole tar in memory.
          await sink.flush();
        }
      } finally {
        await sink.close();
      }
      input = InputFileStream(tar.path);
      final decoder = TarDecoder();
      archive = decoder.decodeBuffer(input, verify: true);
      rawNames = decoder.files.map((entry) => entry.filename).toList();
      for (final entry in decoder.files) {
        if (!['0', '', '\u0000', '2', '5'].contains(entry.typeFlag)) {
          throw const UpdateException('更新包包含硬链接或特殊文件。');
        }
      }
    }
    if (rawNames.length > 60000 || rawNames.isEmpty) {
      throw const UpdateException('更新包文件数量无效。');
    }
    final seen = <String>{};
    for (final name in rawNames) {
      if (!seen.add(safeUpdatePath(name).toLowerCase())) {
        throw const UpdateException('更新包包含重复或大小写冲突的路径。');
      }
    }
    final files = <String, ArchiveFile>{};
    var expanded = 0;
    for (final entry in archive) {
      final name = safeUpdatePath(entry.name);
      expanded += entry.size;
      if (entry.size < 0 ||
          entry.size > _maxEntryBytes ||
          expanded > _maxExpandedBytes) {
        throw const UpdateException('更新包解压后过大。');
      }
      files[name] = entry;
    }
    final String prefix;
    if (windows) {
      prefix = '';
    } else {
      final roots = files.keys.map((name) => name.split('/').first).toSet();
      if (roots.length != 1 ||
          !RegExp(r'^ProjectViewer-[0-9A-Za-z.+-]+-linux-x64$')
              .hasMatch(roots.single)) {
        throw const UpdateException('Linux 更新包目录结构无效。');
      }
      prefix = '${roots.single}/';
    }
    // No entry may be nested beneath a file or link, irrespective of order.
    for (final name in files.keys) {
      var ancestor = p.posix.dirname(name);
      while (ancestor != '.') {
        final parent = files[ancestor];
        if (parent != null && (parent.isFile || parent.isSymbolicLink)) {
          throw const UpdateException('更新包路径穿过文件或符号链接。');
        }
        ancestor = p.posix.dirname(ancestor);
      }
    }
    String resolveLink(String name, Set<String> visited) {
      if (!visited.add(name)) {
        throw const UpdateException('更新包包含循环符号链接。');
      }
      final entry = files[name];
      if (entry == null) {
        // Tar archives may omit explicit directory entries.
        if (files.keys.any((path) => path.startsWith('$name/'))) return name;
        throw const UpdateException('更新包包含失效符号链接。');
      }
      if (!entry.isSymbolicLink) return name;
      final link = entry.nameOfLinkedFile;
      if (windows ||
          link.isEmpty ||
          link.contains('\\') ||
          link.startsWith('/') ||
          RegExp(r'[\x00-\x1f\x7f:]').hasMatch(link)) {
        throw const UpdateException('更新包包含不安全的符号链接。');
      }
      final target = p.posix.normalize(
        p.posix.join(p.posix.dirname(name), link),
      );
      if (!target.startsWith(prefix) ||
          target == prefix.substring(0, prefix.length - 1)) {
        throw const UpdateException('更新包符号链接指向目录外部。');
      }
      safeUpdatePath(target);
      // Disallow resolution through another link ancestor, including a link
      // which happens to point back inside. Only leaf links are needed by Java.
      var ancestor = p.posix.dirname(target);
      while (ancestor != '.') {
        if (files[ancestor]?.isSymbolicLink ?? false) {
          throw const UpdateException('更新包链接路径穿过另一符号链接。');
        }
        ancestor = p.posix.dirname(ancestor);
      }
      return resolveLink(target, visited);
    }

    for (final item in files.entries) {
      if (item.value.isSymbolicLink) resolveLink(item.key, <String>{});
    }
    // Files first, links last: writes can never follow a freshly created link.
    for (final item in files.entries) {
      final entry = item.value;
      if (entry.isSymbolicLink) continue;
      final path = p.joinAll([destination.path, ...item.key.split('/')]);
      if (!entry.isFile) {
        await Directory(path).create(recursive: true);
      } else {
        await Directory(p.dirname(path)).create(recursive: true);
        final output = OutputFileStream(path);
        try {
          entry.writeContent(output);
        } finally {
          await output.close();
        }
        if (await File(path).length() != entry.size) {
          throw const UpdateException('更新包文件长度无效。');
        }
        if (!windows) {
          final permissions = entry.mode & 0x1ff; // Never restore suid/sgid.
          final result = await Process.run('/bin/chmod', [
            (permissions | 0x180).toRadixString(8),
            '--',
            path,
          ]);
          if (result.exitCode != 0) {
            throw const UpdateException('无法设置更新文件权限。');
          }
        }
      }
    }
    for (final item in files.entries) {
      if (item.value.isSymbolicLink) {
        final path = p.joinAll([destination.path, ...item.key.split('/')]);
        await Directory(p.dirname(path)).create(recursive: true);
        await Link(path).create(item.value.nameOfLinkedFile);
      }
    }
    final root = windows
        ? destination
        : Directory(
            p.join(destination.path, prefix.substring(0, prefix.length - 1)),
          );
    await validateUpdateBundle(root, windows: windows);
    return root;
  } on UpdateException {
    rethrow;
  } catch (_) {
    throw const UpdateException('无法解压更新包；文件可能已损坏或目录不可写。');
  } finally {
    await input?.close();
    if (tar != null && await tar.exists()) await tar.delete();
  }
}

Future<void> validateUpdateBundle(
  Directory root, {
  required bool windows,
}) async {
  final requiredFiles = [
    windows ? 'projectviewer.exe' : 'projectviewer',
    windows ? 'flutter_windows.dll' : 'lib/libflutter_linux_gtk.so',
    if (!windows) 'lib/libapp.so',
    if (windows) 'data/app.so',
    'data/icudtl.dat',
    'data/flutter_assets/AssetManifest.bin',
    'parser/projectviewer-mpp-parser.jar',
    windows ? 'parser/runtime/bin/java.exe' : 'parser/runtime/bin/java',
    'parser/runtime/lib/modules',
    windows
        ? 'parser/runtime/bin/server/jvm.dll'
        : 'parser/runtime/lib/server/libjvm.so',
  ];
  for (final relative in requiredFiles) {
    final file = File(p.join(root.path, p.fromUri(relative)));
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() == 0) {
      throw UpdateException('更新包不完整，缺少 $relative。');
    }
  }
  final libs = Directory(p.join(root.path, 'parser', 'lib'));
  if (!await libs.exists() ||
      !await libs
          .list(followLinks: false)
          .any((entry) => entry is File && entry.path.endsWith('.jar'))) {
    throw const UpdateException('更新包缺少 MPP 解析器依赖。');
  }
  if (!windows) {
    for (final relative in ['projectviewer', 'parser/runtime/bin/java']) {
      if ((await File(p.join(root.path, relative)).stat()).mode & 0x49 == 0) {
        throw const UpdateException('更新包缺少应用或 Java 的执行权限。');
      }
    }
  }
}

/// Copy into a newly created sibling on the destination filesystem. Never merge
/// into an existing bundle; the caller retains both the old tree and new tree.
Future<void> copyUpdateTree(Directory source, Directory destination) async {
  if (await FileSystemEntity.type(destination.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw const UpdateException('更新暂存路径已被占用。');
  }
  await destination.create();
  await for (final entity in source.list(followLinks: false)) {
    final path = p.join(destination.path, p.basename(entity.path));
    if (entity is Link) {
      await Link(path).create(await entity.target());
    } else if (entity is Directory) {
      await copyUpdateTree(entity, Directory(path));
    } else if (entity is File) {
      await entity.copy(path);
    } else {
      throw const UpdateException('应用目录包含无法备份的特殊文件。');
    }
  }
}
