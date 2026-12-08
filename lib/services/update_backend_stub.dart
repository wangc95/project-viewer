import 'package:package_info_plus/package_info_plus.dart';

import 'update_models.dart';

UpdateBackend createUpdateBackend() => _UnsupportedUpdateBackend();

class _UnsupportedUpdateBackend implements UpdateBackend {
  @override
  bool get supported => false;

  @override
  Future<String> currentVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  @override
  Future<UpdateTarget> target() async => UpdateTarget.unsupported;

  @override
  Future<String?> macosArchitecture() async => null;

  @override
  Future<void> downloadAndInstall(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) async {
    throw const UpdateException('此平台不支持应用内更新，请从 GitHub 下载桌面版。');
  }

  @override
  Future<String?> takeInstallResult() async => null;

  @override
  void dispose() {}
}
