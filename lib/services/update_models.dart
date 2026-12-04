enum UpdateTarget {
  linuxDeb,
  linuxPortable,
  windowsInstaller,
  windowsPortable,
  unsupported,
}

enum UpdateStage {
  idle,
  checking,
  available,
  downloading,
  installing,
  error,
  unsupported,
}

class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    required this.size,
  });

  final String name;
  final Uri url;
  final int size;
}

class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.asset,
    required this.checksumAsset,
    required this.target,
  });

  final String version;
  final UpdateAsset asset;
  final UpdateAsset checksumAsset;
  final UpdateTarget target;
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

abstract class UpdateBackend {
  bool get supported;
  Future<String> currentVersion();
  Future<UpdateTarget> target();
  Future<void> downloadAndInstall(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  });
  Future<String?> takeInstallResult();
  void dispose();
}
