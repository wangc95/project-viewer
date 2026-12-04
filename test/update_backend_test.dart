import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:project_viewer/services/update_archive.dart';
import 'package:project_viewer/services/update_backend_io.dart';
import 'package:project_viewer/services/update_backend_stub.dart' as stub;
import 'package:project_viewer/services/update_install_helpers.dart';
import 'package:project_viewer/services/update_models.dart';

const root = 'ProjectViewer-1.2.3-linux-x64';
const assetName = '$root.tar.gz';
const releaseBase =
    'https://github.com/wangc95/project-viewer/releases/download/v1.2.3';

Archive fakeBundle({bool windows = false, String? script}) {
  final archive = Archive();
  final files = [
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
    'parser/lib/mpxj.jar',
  ];
  for (final path in files) {
    final bytes = utf8.encode(
      path == 'projectviewer' ? script ?? '#!/bin/sh\nexit 0\n' : 'fake',
    );
    archive.addFile(
      ArchiveFile(windows ? path : '$root/$path', bytes.length, bytes)
        ..mode = 0x1ed,
    );
  }
  return archive;
}

List<int> tarBytes(Archive archive) =>
    GZipEncoder().encode(TarEncoder().encode(archive))!;

Future<void> waitFor(Future<bool> Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!await predicate()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for helper');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('projectviewer-updater-test-');
  });
  test(
    'extracts an optional actual release archive without running code',
    () async {
      final archive = File(Platform.environment['PROJECTVIEWER_TEST_ARCHIVE']!);
      final extracted = await extractUpdateBundle(
        archive,
        Directory(p.join(temp.path, 'real-release')),
        windows: false,
      );
      await validateUpdateBundle(extracted, windows: false);
    },
    skip:
        !Platform.isLinux ||
        !Platform.environment.containsKey('PROJECTVIEWER_TEST_ARCHIVE'),
    timeout: const Timeout(Duration(minutes: 3)),
  );

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test(
    'stub stays unsupported and never calls installation callback',
    () async {
      final backend = stub.createUpdateBackend();
      expect(backend.supported, false);
      expect(await backend.target(), UpdateTarget.unsupported);
      expect(await backend.takeInstallResult(), null);
      backend.dispose();
    },
  );

  test('current version comes from package metadata', () async {
    PackageInfo.setMockInitialValues(
      appName: 'fake',
      packageName: 'fake',
      version: '7.8.9',
      buildNumber: '2',
      buildSignature: '',
    );
    final backend = IoUpdateBackend();
    addTearDown(backend.dispose);
    expect(await backend.currentVersion(), '7.8.9');
  });

  test('checksum requires one exact filename match', () {
    final hash = 'a' * 64;
    expect(
      parseUpdateChecksum(
        '$hash  $assetName\r\n${'b' * 64} *other.zip\n',
        assetName,
      ),
      hash,
    );
    expect(
      () => parseUpdateChecksum('$hash  other-$assetName', assetName),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => parseUpdateChecksum(
        '$hash  $assetName\n$hash  $assetName',
        assetName,
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('URLs are restricted to HTTPS project releases and redirect CDN', () {
    validateUpdateUrl(Uri.parse('$releaseBase/$assetName'));
    validateUpdateUrl(
      Uri.parse('https://release-assets.githubusercontent.com/abc?sig=test'),
      redirect: true,
    );
    for (final url in [
      'http://github.com/wangc95/project-viewer/releases/download/v1/a',
      'https://github.com/other/repo/releases/download/v1/a',
      'https://github.com.evil.test/wangc95/project-viewer/releases/download/v1/a',
      'https://user@github.com/wangc95/project-viewer/releases/download/v1/a',
      'https://release-assets.githubusercontent.com/abc',
    ]) {
      expect(
        () => validateUpdateUrl(Uri.parse(url)),
        throwsA(isA<UpdateException>()),
      );
    }
  });

  test('download proxy only accepts HTTPS project release URLs', () {
    final url = Uri.parse('https://gh-proxy.org/$releaseBase/$assetName');
    validateUpdateUrl(url, allowProxy: true);
    expect(() => validateUpdateUrl(url), throwsA(isA<UpdateException>()));
    for (final url in [
      'http://gh-proxy.org/$releaseBase/$assetName',
      'https://user@gh-proxy.org/$releaseBase/$assetName',
      'https://gh-proxy.org:444/$releaseBase/$assetName',
      'https://gh-proxy.org.evil.test/$releaseBase/$assetName',
      'https://gh-proxy.org/https://github.com/other/repo/releases/download/v1/a',
      'https://gh-proxy.org/http://github.com/wangc95/project-viewer/releases/download/v1/a',
      'https://gh-proxy.org/https://evil.test/package',
      'https://gh-proxy.org/$releaseBase/$assetName#fragment',
    ]) {
      expect(
        () =>
            validateUpdateUrl(Uri.parse(url), allowProxy: true, redirect: true),
        throwsA(isA<UpdateException>()),
        reason: url,
      );
    }
  });

  test('rejects traversal, absolute names and Windows path aliases', () {
    for (final name in [
      '../escape',
      '/absolute',
      r'C:\escape',
      'foo/../bar',
      'foo//bar',
      'NUL.txt',
      'foo/COM1',
      'foo.',
      'foo ',
      'file:stream',
      'line\nname',
    ]) {
      expect(
        () => safeUpdatePath(name),
        throwsA(isA<UpdateException>()),
        reason: name,
      );
    }
  });

  test('extracts complete Linux bundle with safe Java legal symlink', () async {
    final archive = fakeBundle();
    archive.addFile(
      ArchiveFile(
        '$root/parser/runtime/legal/java.base/LICENSE',
        4,
        utf8.encode('test'),
      ),
    );
    archive.addFile(
      ArchiveFile('$root/parser/runtime/legal/java.xml/LICENSE', 0, <int>[])
        ..isSymbolicLink = true
        ..nameOfLinkedFile = '../java.base/LICENSE',
    );
    archive.addFile(
      ArchiveFile('$root/literal%2Fname', 4, utf8.encode('test')),
    );
    final package = await File(p.join(temp.path, 'bundle.tar.gz'))
        .writeAsBytes(tarBytes(archive));
    final bundle = await extractUpdateBundle(
      package,
      Directory(p.join(temp.path, 'stage')),
      windows: false,
    );
    expect(
      await File(p.join(bundle.path, 'parser/runtime/legal/java.xml/LICENSE'))
          .readAsString(),
      'test',
    );
    expect(await File(p.join(bundle.path, 'literal%2Fname')).exists(), true);
    final sibling = Directory(p.join(temp.path, 'sibling'));
    await copyUpdateTree(bundle, sibling);
    await validateUpdateBundle(sibling, windows: false);
    expect(
      await Link(p.join(sibling.path, 'parser/runtime/legal/java.xml/LICENSE'))
          .target(),
      '../java.base/LICENSE',
    );
  }, skip: !Platform.isLinux);

  test('extracts flat Windows zip bundle without executing it', () async {
    final package = await File(p.join(temp.path, 'bundle.zip'))
        .writeAsBytes(ZipEncoder().encode(fakeBundle(windows: true))!);
    final bundle = await extractUpdateBundle(
      package,
      Directory(p.join(temp.path, 'stage')),
      windows: true,
    );
    expect(await File(p.join(bundle.path, 'projectviewer.exe')).exists(), true);
  });

  for (final kind in [
    'outside-link',
    'link-ancestor',
    'cycle',
    'missing-bundle',
    'duplicate-case',
    'traversal',
  ]) {
    test('rejects archive $kind before installation', () async {
      final archive = kind == 'missing-bundle' ? Archive() : fakeBundle();
      switch (kind) {
        case 'outside-link':
          archive.addFile(
            ArchiveFile('$root/link', 0, <int>[])
              ..isSymbolicLink = true
              ..nameOfLinkedFile = '../../outside',
          );
        case 'link-ancestor':
          archive.addFile(
            ArchiveFile('$root/link', 0, <int>[])
              ..isSymbolicLink = true
              ..nameOfLinkedFile = 'data',
          );
          archive.addFile(ArchiveFile('$root/link/child', 1, [0]));
        case 'cycle':
          archive.addFile(
            ArchiveFile('$root/a', 0, <int>[])
              ..isSymbolicLink = true
              ..nameOfLinkedFile = 'b',
          );
          archive.addFile(
            ArchiveFile('$root/b', 0, <int>[])
              ..isSymbolicLink = true
              ..nameOfLinkedFile = 'a',
          );
        case 'missing-bundle':
          archive.addFile(ArchiveFile('$root/readme', 1, [0]));
        case 'duplicate-case':
          archive.addFile(ArchiveFile('$root/PROJECTVIEWER', 1, [0]));
        case 'traversal':
          archive.addFile(ArchiveFile('$root/../../outside', 1, [0]));
      }
      final package = await File(p.join(temp.path, 'bundle.tar.gz'))
          .writeAsBytes(tarBytes(archive));
      await expectLater(
        extractUpdateBundle(
          package,
          Directory(p.join(temp.path, 'stage')),
          windows: false,
        ),
        throwsA(isA<UpdateException>()),
      );
      expect(await File(p.join(temp.path, 'outside')).exists(), false);
    }, skip: !Platform.isLinux);
  }

  test(
    'refuses occupied extraction and copy paths without modifying them',
    () async {
      final source = Directory(p.join(temp.path, 'source'));
      final destination = Directory(p.join(temp.path, 'occupied'));
      await source.create();
      await destination.create();
      final marker = await File(p.join(destination.path, 'user-notes'))
          .writeAsString('keep');
      await expectLater(
        copyUpdateTree(source, destination),
        throwsA(isA<UpdateException>()),
      );
      await expectLater(
        extractUpdateBundle(File('unused'), destination, windows: false),
        throwsA(isA<UpdateException>()),
      );
      expect(await marker.readAsString(), 'keep');
    },
  );

  for (final broken in [false, true]) {
    test(
      'Linux helper waits for exit and ${broken ? 'rolls back failed launch' : 'swaps with preserved backup'}',
      () async {
        final app = Directory(p.join(temp.path, "app with ' quote"));
        final candidate = Directory(p.join(temp.path, 'staged'));
        final backup = Directory(p.join(temp.path, 'backup'));
        final work = Directory(p.join(temp.path, 'work'));
        await app.create();
        await candidate.create();
        await work.create();
        final launched = File(p.join(temp.path, 'launched-pid'));
        // All executed scripts and replacement directories belong to this temp.
        final script =
            '#!/bin/bash\nprintf "%s" "\$\$" > "${launched.path}"\nexec /bin/sleep 30\n';
        await File(p.join(app.path, 'projectviewer')).writeAsString(script);
        await File(p.join(app.path, 'user-notes')).writeAsString('preserve me');
        await File(p.join(candidate.path, 'projectviewer'))
            .writeAsString(broken ? '#!/bin/sh\nexit 42\n' : script);
        await Process.run('/bin/chmod', [
          '755',
          p.join(app.path, 'projectviewer'),
          p.join(candidate.path, 'projectviewer'),
        ]);
        final helper = await File(p.join(work.path, 'helper.sh'))
            .writeAsString(linuxUpdateHelper);
        final parent = await Process.start('/bin/sleep', ['30']);
        final process = await Process.start('/bin/bash', [
          helper.path,
          'portable',
          '${parent.pid}',
          work.path,
          app.path,
          candidate.path,
          backup.path,
          '',
          '',
        ]);
        unawaited(process.stdout.drain<void>());
        unawaited(process.stderr.drain<void>());
        addTearDown(() async {
          parent.kill();
          process.kill();
          if (await launched.exists()) {
            Process.killPid(int.parse(await launched.readAsString()));
          }
          await parent.exitCode;
          await process.exitCode;
        });
        await waitFor(() => File(p.join(work.path, 'ready')).exists());
        await File(p.join(work.path, 'commit')).writeAsString('commit');
        await Future<void>.delayed(const Duration(milliseconds: 600));
        expect(
          await File(p.join(app.path, 'user-notes')).readAsString(),
          'preserve me',
        );
        expect(await backup.exists(), false);
        parent.kill();
        await parent.exitCode;
        final result = File(p.join(work.path, 'result.txt'));
        await waitFor(result.exists);
        final message = await result.readAsString();
        if (broken) {
          expect(message, contains('回滚'));
          expect(
            await File(p.join(app.path, 'user-notes')).readAsString(),
            'preserve me',
          );
          expect(await candidate.exists(), true);
        } else {
          expect(message, contains('完成'));
          expect(
            await File(p.join(backup.path, 'user-notes')).readAsString(),
            'preserve me',
          );
        }
      },
      skip: !Platform.isLinux,
    );
  }

  for (final failure in [
    'checksum',
    'truncated',
    'redirect',
    'timeout',
    'helper',
  ]) {
    test(
      'backend preserves app on $failure failure and never requests shutdown',
      () async {
        final app = Directory(p.join(temp.path, 'app'));
        await app.create();
        final executable = await File(p.join(app.path, 'projectviewer'))
            .writeAsString('original');
        final bytes = tarBytes(fakeBundle());
        final hash = failure == 'checksum'
            ? '0' * 64
            : sha256.convert(bytes).toString();
        final checksums = utf8.encode('$hash  $assetName\n');
        var shutdown = false;
        final requestedUrls = <Uri>[];
        final client = MockClient((request) async {
          requestedUrls.add(request.url);
          if (failure == 'timeout') {
            await Future<void>.delayed(const Duration(milliseconds: 80));
          }
          if (failure == 'redirect') {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://evil.test/package'},
            );
          }
          if (request.url.path.endsWith('/SHA256SUMS')) {
            return http.Response.bytes(checksums, 200);
          }
          return http.Response.bytes(
            failure == 'truncated' ? bytes.sublist(0, bytes.length - 1) : bytes,
            200,
          );
        });
        final backend = IoUpdateBackend(
          client: client,
          executable: executable.path,
          supportDirectory: () async => temp,
          shutdown: () async {
            shutdown = true;
          },
          parentPid: 2147483647,
          downloadTimeout: failure == 'timeout'
              ? const Duration(milliseconds: 10)
              : const Duration(seconds: 10),
        );
        addTearDown(backend.dispose);
        final release = UpdateRelease(
          version: '1.2.3',
          target: UpdateTarget.linuxPortable,
          asset: UpdateAsset(
            name: assetName,
            url: Uri.parse('$releaseBase/$assetName'),
            size: bytes.length,
          ),
          checksumAsset: UpdateAsset(
            name: 'SHA256SUMS',
            url: Uri.parse('$releaseBase/SHA256SUMS'),
            size: checksums.length,
          ),
        );
        await expectLater(
          backend.downloadAndInstall(
            release,
            onProgress: (_) {},
            onInstalling: () {},
          ),
          throwsA(isA<UpdateException>()),
        );
        expect(requestedUrls, [
          Uri.parse('https://gh-proxy.org/$releaseBase/SHA256SUMS'),
          if (failure != 'timeout' && failure != 'redirect')
            Uri.parse('https://gh-proxy.org/$releaseBase/$assetName'),
        ]);
        expect(shutdown, false);
        expect(await executable.readAsString(), 'original');
      },
      skip: !Platform.isLinux,
    );
  }

  test('takes durable failure once and preserves diagnostic file', () async {
    final run = Directory(p.join(temp.path, 'updates', 'run'));
    await run.create(recursive: true);
    await File(p.join(run.path, 'result.txt')).writeAsString('更新失败：test');
    final backend = IoUpdateBackend(supportDirectory: () async => temp);
    addTearDown(backend.dispose);
    expect(await backend.takeInstallResult(), contains('更新失败：test'));
    expect(await backend.takeInstallResult(), null);
    expect(await File(p.join(run.path, 'result-read.txt')).exists(), true);
  });
}
