import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:project_viewer/services/app_updates.dart';

Map<String, Object?> releaseData({String version = '0.0.10'}) {
  final names = [
    'projectviewer_${version}_amd64.deb',
    'ProjectViewer-$version-linux-x64.tar.gz',
    'ProjectViewer-$version-windows-x64-setup.exe',
    'ProjectViewer-$version-windows-x64-portable.zip',
    'ProjectViewer-$version-macos-x64.dmg',
    'ProjectViewer-$version-macos-arm64.dmg',
    'SHA256SUMS',
    'SHA256SUMS-windows-x64.txt',
    'SHA256SUMS-macos-x64.txt',
    'SHA256SUMS-macos-arm64.txt',
  ];
  return {
    'tag_name': 'v$version',
    'draft': false,
    'prerelease': false,
    'assets': [
      for (final name in names)
        {
          'name': name,
          'size': 100,
          'browser_download_url':
              'https://github.com/wangc95/project-viewer/releases/download/v$version/$name',
        },
    ],
  };
}

class FakeBackend implements UpdateBackend {
  @override
  bool supported = true;
  String? macosArch = 'arm64';
  @override
  Future<String> currentVersion() async => '0.0.3';
  @override
  Future<UpdateTarget> target() async => UpdateTarget.linuxPortable;
  @override
  Future<String?> macosArchitecture() async => macosArch;
  @override
  Future<String?> takeInstallResult() async => null;
  @override
  Future<void> downloadAndInstall(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) async {}
  @override
  void dispose() {}
}

class FakeService implements UpdateService {
  @override
  bool supported = true;
  int checks = 0;
  int installs = 0;
  bool disposed = false;
  String installedVersion = '0.0.3';
  String? previousResult;
  UpdateRelease? installedRelease;
  Object? error;
  Completer<String>? pendingVersion;
  Completer<UpdateRelease?>? pending;
  Completer<void>? pendingInstall;
  void Function(double?)? progress;
  void Function()? installing;
  UpdateRelease? available = GitHubUpdateService.parseRelease(
    releaseData(),
    '0.0.3',
    UpdateTarget.linuxPortable,
  );

  @override
  Future<String> currentVersion() async =>
      pendingVersion == null ? installedVersion : pendingVersion!.future;
  @override
  Future<String?> takeInstallResult() async => previousResult;
  @override
  Future<UpdateRelease?> check(String currentVersion) async {
    checks++;
    if (error case final error?) throw error;
    return pending == null ? available : pending!.future;
  }

  @override
  Future<void> install(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) async {
    installs++;
    installedRelease = release;
    progress = onProgress;
    installing = onInstalling;
    if (error case final error?) throw error;
    await pendingInstall?.future;
    onInstalling();
  }

  @override
  void dispose() => disposed = true;
}

void main() {
  group('GitHub release selection', () {
    test('matches every package mode and compares numeric versions', () {
      final expected = {
        UpdateTarget.linuxDeb: 'projectviewer_0.0.10_amd64.deb',
        UpdateTarget.linuxPortable: 'ProjectViewer-0.0.10-linux-x64.tar.gz',
        UpdateTarget.windowsInstaller:
            'ProjectViewer-0.0.10-windows-x64-setup.exe',
        UpdateTarget.windowsPortable:
            'ProjectViewer-0.0.10-windows-x64-portable.zip',
        UpdateTarget.macosPortable: 'ProjectViewer-0.0.10-macos-arm64.dmg',
        UpdateTarget.macosApplications: 'ProjectViewer-0.0.10-macos-arm64.dmg',
      };
      for (final entry in expected.entries) {
        final release = GitHubUpdateService.parseRelease(
          releaseData(),
          '0.0.9',
          entry.key,
          macosArchitecture: 'arm64',
        )!;
        expect(release.version, '0.0.10');
        expect(release.asset.name, entry.value);
        expect(release.target, entry.key);
        expect(
          release.checksumAsset.name,
          switch (entry.key) {
            UpdateTarget.windowsInstaller ||
            UpdateTarget.windowsPortable => 'SHA256SUMS-windows-x64.txt',
            UpdateTarget.macosPortable ||
            UpdateTarget.macosApplications => 'SHA256SUMS-macos-arm64.txt',
            _ => 'SHA256SUMS',
          },
        );
      }
    });

    test('ignores equal, older and build-only releases', () {
      for (final version in ['0.0.3', '0.0.2', '0.0.3+99']) {
        expect(
          GitHubUpdateService.parseRelease(
            releaseData(version: version),
            '0.0.3+4',
            UpdateTarget.linuxPortable,
          ),
          isNull,
        );
      }
    });

    test('ignores drafts and prereleases including mislabeled tags', () {
      for (final flag in ['draft', 'prerelease']) {
        expect(
          GitHubUpdateService.parseRelease(
            {...releaseData(), flag: true},
            '0.0.3',
            UpdateTarget.linuxPortable,
          ),
          isNull,
        );
      }
      expect(
        GitHubUpdateService.parseRelease(
          releaseData(version: '0.0.10-beta.1'),
          '0.0.3',
          UpdateTarget.linuxPortable,
        ),
        isNull,
      );
    });

    test('rejects missing checksum, duplicate assets and foreign URLs', () {
      final noChecksum = releaseData();
      (noChecksum['assets'] as List).removeWhere(
        (item) => (item as Map)['name'] == 'SHA256SUMS',
      );
      final duplicate = releaseData();
      (duplicate['assets'] as List).add((duplicate['assets'] as List)[1]);
      final foreign = releaseData();
      ((foreign['assets'] as List)[1] as Map)['browser_download_url'] = 'https://github.com/other/repo/releases/download/v0.0.10/package.tar.gz';
      for (final data in [noChecksum, duplicate, foreign]) {
        expect(
          () => GitHubUpdateService.parseRelease(
            data,
            '0.0.3',
            UpdateTarget.linuxPortable,
          ),
          throwsA(isA<UpdateException>()),
        );
      }
    });

    test(
      'rejects unsupported architectures only when newer release exists',
      () {
        expect(
          () => GitHubUpdateService.parseRelease(
            releaseData(),
            '0.0.3',
            UpdateTarget.unsupported,
          ),
          throwsA(isA<UpdateException>()),
        );
        expect(
          GitHubUpdateService.parseRelease(
            releaseData(),
            '0.0.10',
            UpdateTarget.unsupported,
          ),
          isNull,
        );
      },
    );

    test('selects the macOS image matching the running CPU', () {
      for (final entry in {
        'arm64': UpdateTarget.macosPortable,
        'x86_64': UpdateTarget.macosApplications,
      }.entries) {
        final release = GitHubUpdateService.parseRelease(
          releaseData(),
          '0.0.9',
          entry.value,
          macosArchitecture: entry.key,
        )!;
        final suffix = entry.key == 'arm64' ? 'arm64' : 'x64';
        expect(release.asset.name, 'ProjectViewer-0.0.10-macos-$suffix.dmg');
        expect(
          release.checksumAsset.name,
          'SHA256SUMS-macos-$suffix.txt',
        );
      }
    });

    test('refuses macOS updates without a known CPU architecture', () {
      expect(
        () => GitHubUpdateService.parseRelease(
          releaseData(),
          '0.0.9',
          UpdateTarget.macosPortable,
        ),
        throwsA(isA<UpdateException>()),
      );
    });

    test('requires both macOS images so either machine can update', () {
      // A release built for one architecture only must not silently satisfy
      // the other; the failing lookup surfaces as a missing-asset error.
      final data = releaseData();
      (data['assets'] as List).removeWhere(
        (item) => (item as Map)['name'] == 'ProjectViewer-0.0.10-macos-arm64.dmg',
      );
      expect(
        () => GitHubUpdateService.parseRelease(
          data,
          '0.0.9',
          UpdateTarget.macosPortable,
          macosArchitecture: 'arm64',
        ),
        throwsA(isA<UpdateException>()),
      );
      // The Intel asset is still selectable.
      expect(
        GitHubUpdateService.parseRelease(
          data,
          '0.0.9',
          UpdateTarget.macosPortable,
          macosArchitecture: 'x86_64',
        )!.asset.name,
        'ProjectViewer-0.0.10-macos-x64.dmg',
      );
    });
  });

  group('GitHub requests', () {
    test('uses repository latest endpoint and required headers', () async {
      final service = GitHubUpdateService(
        backend: FakeBackend(),
        client: MockClient((request) async {
          expect(request.url, GitHubUpdateService.latestReleaseUrl);
          expect(request.headers['User-Agent'], 'ProjectViewer-Updater');
          expect(request.headers['X-GitHub-Api-Version'], '2022-11-28');
          return http.Response(jsonEncode(releaseData()), 200);
        }),
      );
      addTearDown(service.dispose);
      expect((await service.check('0.0.3'))?.version, '0.0.10');
    });

    test('handles absent release, rate limits and invalid responses', () async {
      for (final code in [404, 403, 429, 500, 200]) {
        final service = GitHubUpdateService(
          backend: FakeBackend(),
          client: MockClient((_) async => http.Response('invalid', code)),
        );
        addTearDown(service.dispose);
        if (code == 404) {
          expect(await service.check('0.0.3'), isNull);
        } else {
          await expectLater(
            service.check('0.0.3'),
            throwsA(isA<UpdateException>()),
          );
        }
      }
    });

    test('times out with a retryable message', () async {
      final pending = Completer<http.Response>();
      final service = GitHubUpdateService(
        backend: FakeBackend(),
        requestTimeout: const Duration(milliseconds: 10),
        client: MockClient((_) => pending.future),
      );
      addTearDown(service.dispose);
      await expectLater(
        service.check('0.0.3'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('超时'),
          ),
        ),
      );
      pending.complete(http.Response('{}', 200));
    });
  });

  group('Update controller', () {
    test('initializes once and preserves installer feedback', () async {
      final service = FakeService()..previousResult = '上次更新失败，已恢复原版本。';
      final controller = UpdateController(service: service);
      addTearDown(controller.dispose);
      await Future.wait([controller.initialize(), controller.initialize()]);
      expect(controller.version, '0.0.3');
      expect(service.checks, 1);
      expect(controller.stage, UpdateStage.available);
      expect(controller.message, contains('恢复原版本'));
    });

    test('guards parallel checks and permits a retry after failure', () async {
      final service = FakeService()..pending = Completer<UpdateRelease?>();
      final controller = UpdateController(service: service);
      addTearDown(controller.dispose);
      final first = controller.check();
      await Future<void>.delayed(Duration.zero);
      await controller.check();
      expect(service.checks, 1);
      expect(controller.busy, isTrue);
      service.pending!.completeError(const UpdateException('网络中断'));
      await first;
      expect(controller.stage, UpdateStage.error);
      expect(controller.message, '网络中断');
      service.pending = null;
      service.available = null;
      await controller.check();
      expect(controller.stage, UpdateStage.idle);
      expect(controller.message, isNull);
    });

    test('downloads only on request and tracks progress and handoff', () async {
      final service = FakeService()..pendingInstall = Completer<void>();
      final controller = UpdateController(service: service);
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(service.installs, 0);
      final install = controller.install();
      await controller.install();
      expect(service.installs, 1);
      expect(controller.stage, UpdateStage.downloading);
      service.progress!(0.42);
      expect(controller.progress, 0.42);
      service.installing!();
      expect(controller.stage, UpdateStage.installing);
      service.pendingInstall!.complete();
      await install;
      expect(controller.stage, UpdateStage.installing);
    });

    test(
      'keeps release available after installation fails for retry',
      () async {
        final service = FakeService();
        final controller = UpdateController(service: service);
        addTearDown(controller.dispose);
        await controller.initialize();
        service.error = const UpdateException('校验失败');
        await controller.install();
        expect(controller.stage, UpdateStage.error);
        expect(controller.release, isNotNull);
        expect(controller.message, '校验失败');
        service.error = null;
        await controller.install();
        expect(service.installs, 2);
        expect(controller.stage, UpdateStage.installing);
      },
    );

    test('does not notify after disposal during a request', () async {
      final service = FakeService()..pending = Completer<UpdateRelease?>();
      final controller = UpdateController(service: service);
      final check = controller.check();
      await Future<void>.delayed(Duration.zero);
      controller.dispose();
      service.pending!.complete(service.available);
      await check;
      expect(service.disposed, isTrue);
    });

    test(
      'retains rollback feedback when startup check fails offline',
      () async {
        final service = FakeService()
          ..previousResult = '已恢复原版本'
          ..error = const UpdateException('网络中断');
        final controller = UpdateController(service: service);
        addTearDown(controller.dispose);
        await controller.initialize();
        expect(controller.message, contains('已恢复原版本'));
        expect(controller.message, contains('网络中断'));
        service.error = null;
        await controller.check();
        expect(controller.message, '已恢复原版本');
      },
    );

    test('blocks manual checks while reading startup version', () async {
      final service = FakeService()..pendingVersion = Completer<String>();
      final controller = UpdateController(service: service);
      addTearDown(controller.dispose);
      final startup = controller.initialize();
      expect(controller.busy, isTrue);
      await controller.check();
      expect(service.checks, 0);
      service.pendingVersion!.complete('0.0.3');
      await startup;
      expect(service.checks, 1);
    });

    test('refreshes stale assets before retrying a failed download', () async {
      final service = FakeService();
      final controller = UpdateController(service: service);
      addTearDown(controller.dispose);
      await controller.initialize();
      service.error = const UpdateException('下载失败');
      await controller.install();
      service.error = null;
      service.available = GitHubUpdateService.parseRelease(
        releaseData(version: '0.0.11'),
        '0.0.3',
        UpdateTarget.linuxPortable,
      );
      await controller.install();
      expect(service.installedRelease!.version, '0.0.11');
      expect(service.checks, 2);
    });

    test('unsupported targets do not request updates', () async {
      final service = FakeService()..supported = false;
      final controller = UpdateController(service: service);
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.stage, UpdateStage.unsupported);
      expect(service.checks, 0);
    });
  });
}
