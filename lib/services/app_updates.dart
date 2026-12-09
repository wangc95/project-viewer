import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_backend.dart' as platform;
import 'update_models.dart';

export 'update_models.dart';

abstract class UpdateService {
  bool get supported;
  Future<String> currentVersion();
  Future<UpdateRelease?> check(String currentVersion);
  Future<void> install(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  });
  Future<String?> takeInstallResult();
  void dispose();
}

class GitHubUpdateService implements UpdateService {
  GitHubUpdateService({
    http.Client? client,
    UpdateBackend? backend,
    this.requestTimeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _backend = backend ?? platform.createUpdateBackend();

  static final latestReleaseUrl = Uri.https(
    'api.github.com',
    '/repos/wangc95/project-viewer/releases/latest',
  );
  final http.Client _client;
  final UpdateBackend _backend;
  final Duration requestTimeout;

  @override
  bool get supported => _backend.supported;

  @override
  Future<String> currentVersion() => _backend.currentVersion();

  @override
  Future<UpdateRelease?> check(String currentVersion) async {
    if (!supported) return null;
    try {
      final response = await _client
          .get(
            latestReleaseUrl,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
              'User-Agent': 'ProjectViewer-Updater',
            },
          )
          .timeout(requestTimeout);
      if (response.statusCode == 404) return null;
      if (response.statusCode == 403 || response.statusCode == 429) {
        throw const UpdateException('GitHub 暂时限制了检查请求，请稍后重试。');
      }
      if (response.statusCode != 200) {
        throw UpdateException('检查更新失败（HTTP ${response.statusCode}），请稍后重试。');
      }
      if (response.bodyBytes.length > 4 * 1024 * 1024) {
        throw const UpdateException('更新信息过大，请稍后重试。');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map<String, dynamic>) {
        throw const UpdateException('GitHub 返回的更新信息无效。');
      }
      return parseRelease(
        data,
        currentVersion,
        await _backend.target(),
        macosArchitecture: await _backend.macosArchitecture(),
      );
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('检查更新超时，请检查网络后重试。');
    } on FormatException {
      throw const UpdateException('GitHub 返回的版本或更新信息无效。');
    } catch (_) {
      throw const UpdateException('无法连接 GitHub，请检查网络后重试。');
    }
  }

  static UpdateRelease? parseRelease(
    Map<String, dynamic> data,
    String currentVersion,
    UpdateTarget target, {
    String? macosArchitecture,
  }) {
    if (data['draft'] == true || data['prerelease'] == true) return null;
    final tag = data['tag_name'];
    if (tag is! String) {
      throw const UpdateException('Release 缺少版本标签。');
    }
    final latest = Version.parse(tag.startsWith('v') ? tag.substring(1) : tag);
    final current = Version.parse(
      currentVersion.startsWith('v')
          ? currentVersion.substring(1)
          : currentVersion,
    );
    final latestPrecedence = Version.parse(latest.toString().split('+').first);
    final currentPrecedence = Version.parse(
      current.toString().split('+').first,
    );
    if (latest.isPreRelease || latestPrecedence <= currentPrecedence) {
      return null;
    }
    if (target == UpdateTarget.unsupported) {
      throw const UpdateException('发现新版本，但当前平台或安装方式暂不支持自动升级。');
    }
    final version = latest.toString();
    final (packageName, checksumName) = switch (target) {
      UpdateTarget.linuxDeb => (
        'projectviewer_${version}_amd64.deb',
        'SHA256SUMS',
      ),
      UpdateTarget.linuxPortable => (
        'ProjectViewer-$version-linux-x64.tar.gz',
        'SHA256SUMS',
      ),
      UpdateTarget.windowsInstaller => (
        'ProjectViewer-$version-windows-x64-setup.exe',
        'SHA256SUMS-windows-x64.txt',
      ),
      UpdateTarget.windowsPortable => (
        'ProjectViewer-$version-windows-x64-portable.zip',
        'SHA256SUMS-windows-x64.txt',
      ),
      UpdateTarget.macosPortable || UpdateTarget.macosApplications => (
        'ProjectViewer-$version-macos-${_macosArch(macosArchitecture)}.dmg',
        'SHA256SUMS-macos-${_macosArch(macosArchitecture)}.txt',
      ),
      UpdateTarget.unsupported => throw const UpdateException('不支持的更新平台。'),
    };
    final assets = data['assets'];
    if (assets is! List) {
      throw const UpdateException('新版本尚未提供更新包，请稍后重试。');
    }
    UpdateAsset findAsset(String name) {
      final matches = assets.where(
        (item) => item is Map && item['name'] == name,
      );
      if (matches.length != 1) {
        throw UpdateException('新版本缺少更新文件 $name，请等待 Release 发布完成后重试。');
      }
      final item = matches.single as Map;
      final url = Uri.tryParse(item['browser_download_url']?.toString() ?? '');
      final size = item['size'];
      if (url == null ||
          url.scheme != 'https' ||
          url.host != 'github.com' ||
          url.userInfo.isNotEmpty ||
          url.hasPort ||
          url.hasQuery ||
          url.hasFragment ||
          !listEquals(url.pathSegments, [
            'wangc95',
            'project-viewer',
            'releases',
            'download',
            tag,
            name,
          ]) ||
          size is! int ||
          size <= 0) {
        throw UpdateException('更新文件 $name 的下载信息无效。');
      }
      return UpdateAsset(name: name, url: url, size: size);
    }

    return UpdateRelease(
      version: version,
      notes: _releaseNotes(data['body']),
      asset: findAsset(packageName),
      checksumAsset: findAsset(checksumName),
      target: target,
    );
  }

  @override
  Future<void> install(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) => _backend.downloadAndInstall(
    release,
    onProgress: onProgress,
    onInstalling: onInstalling,
  );

  @override
  Future<String?> takeInstallResult() => _backend.takeInstallResult();

  @override
  void dispose() {
    _client.close();
    _backend.dispose();
  }
}

/// Package names use the release asset spelling, not the machine's uname
/// value: macOS reports arm64/x86_64 while the asset suffix is arm64/x64.
String _macosArch(String? architecture) => switch (architecture) {
  'arm64' => 'arm64',
  'x86_64' => 'x64',
  _ => throw const UpdateException('无法确定 macOS 处理器架构，请手动下载安装包。'),
};

/// Release bodies come from a remote response, so bound their length and
/// normalize line endings before the prompt parses them as Markdown. The body
/// is kept as Markdown; rendering happens in the prompt.
String _releaseNotes(Object? body) {
  if (body is! String) return '';
  const maxLength = 8000;
  final text = body.replaceAll('\r\n', '\n').trim();
  return text.length <= maxLength ? text : '${text.substring(0, maxLength)}…';
}

/// Durable "skip this release" choice. Injectable so tests and unsupported
/// platforms never need the preference plugin.
abstract class IgnoredUpdateStore {
  Future<String?> read();
  Future<void> write(String version);
}

class PreferencesIgnoredUpdateStore implements IgnoredUpdateStore {
  const PreferencesIgnoredUpdateStore();

  /// Version the user chose to skip; it stays quiet on later launches until a
  /// newer release appears.
  static const key = 'ignored_update_version_v1';

  @override
  Future<String?> read() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(key);
  }

  @override
  Future<void> write(String version) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(key, version);
  }
}

class UpdateController extends ChangeNotifier {
  UpdateController({UpdateService? service, IgnoredUpdateStore? ignoredStore})
    : _service = service ?? GitHubUpdateService(),
      _ignoredStore = ignoredStore ?? const PreferencesIgnoredUpdateStore();

  final UpdateService _service;
  final IgnoredUpdateStore _ignoredStore;
  String version = '';
  UpdateStage stage = UpdateStage.idle;
  UpdateRelease? release;
  String? ignoredVersion;
  String? _message;
  String? _installResult;
  String? get message {
    final messages = [_installResult, _message].whereType<String>().toList();
    return messages.isEmpty ? null : messages.join('\n\n');
  }

  double? progress;
  bool _disposed = false;
  Future<void>? _initialization;

  bool get supported => _service.supported;
  bool get busy => switch (stage) {
    UpdateStage.checking ||
    UpdateStage.downloading ||
    UpdateStage.installing => true,
    _ => false,
  };

  /// True once the skipped version has been read, including a failed or empty
  /// read. Automatic prompts wait for it so a stored skip is never ignored.
  bool ignoredVersionLoaded = false;

  /// Whether an update deserves a prompt without the user asking again.
  bool get promptsUpdate =>
      release != null &&
      stage == UpdateStage.available &&
      ignoredVersion != release!.version;

  bool isIgnored(String version) => ignoredVersion == version;

  /// Remembers the skipped version so the startup prompt does not repeat it.
  Future<void> ignore() async {
    final available = release;
    if (_disposed || available == null) return;
    ignoredVersion = available.version;
    _changed();
    try {
      await _ignoredStore.write(available.version);
    } catch (_) {
      // Skipping is best effort: the prompt stays closed for this session even
      // when the preference cannot be stored.
    }
  }

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    if (_disposed) return;
    stage = UpdateStage.checking;
    _changed();
    try {
      final current = await _service.currentVersion();
      if (_disposed) return;
      // Validate before enabling updates; never guess an installed version.
      Version.parse(current);
      version = current;
      try {
        _installResult = await _service.takeInstallResult();
      } catch (_) {
        // An unreadable previous result must not prevent a new check.
      }
      await _loadIgnoredVersion();
      if (_disposed) return;
      stage = UpdateStage.idle;
      await check();
    } catch (error) {
      if (_disposed) return;
      stage = supported ? UpdateStage.error : UpdateStage.unsupported;
      _message = _errorMessage(error, '无法读取当前应用版本，请重新启动后重试。');
      _changed();
    }
  }

  Future<void> _loadIgnoredVersion() async {
    try {
      final ignored = await _ignoredStore.read();
      if (_disposed) return;
      if (ignored != null && ignored.isNotEmpty) ignoredVersion = ignored;
    } catch (_) {
      // A missing preference store only means skipped versions prompt again.
    } finally {
      if (!_disposed) {
        ignoredVersionLoaded = true;
        _changed();
      }
    }
  }

  Future<void> check() async {
    if (_disposed || busy) return;
    if (!supported) {
      stage = UpdateStage.unsupported;
      _changed();
      return;
    }
    stage = UpdateStage.checking;
    _message = null;
    _changed();
    try {
      if (version.isEmpty) version = await _service.currentVersion();
      if (_disposed) return;
      final available = await _service.check(version);
      if (_disposed) return;
      release = available;
      stage = available == null ? UpdateStage.idle : UpdateStage.available;
    } catch (error) {
      if (_disposed) return;
      stage = UpdateStage.error;
      _message = _errorMessage(error, '检查更新失败，请检查网络后重试。');
    }
    _changed();
  }

  Future<void> install() async {
    if (_disposed || busy || release == null) return;
    // A failed download may refer to assets replaced by a newer Release.
    if (stage == UpdateStage.error) {
      await check();
      if (_disposed || stage != UpdateStage.available) return;
    }
    final available = release;
    if (available == null) return;
    stage = UpdateStage.downloading;
    _message = null;
    progress = null;
    _changed();
    try {
      await _service.install(
        available,
        onProgress: (value) {
          if (_disposed) return;
          progress = value?.clamp(0.0, 1.0);
          _changed();
        },
        onInstalling: () {
          if (_disposed) return;
          stage = UpdateStage.installing;
          _changed();
        },
      );
      if (_disposed) return;
      stage = UpdateStage.installing;
    } catch (error) {
      if (_disposed) return;
      stage = UpdateStage.error;
      _message = _errorMessage(error, '更新安装失败，请稍后重试。');
    }
    _changed();
  }

  String _errorMessage(Object error, String fallback) =>
      error is UpdateException ? error.message : fallback;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _service.dispose();
    super.dispose();
  }
}
