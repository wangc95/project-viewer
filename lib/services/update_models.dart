enum UpdateTarget {
  linuxDeb,
  linuxPortable,
  windowsInstaller,
  windowsPortable,

  /// macOS bundle in a position the user can rewrite without elevation.
  macosPortable,

  /// macOS bundle installed under /Applications, replaced through one
  /// administrator authorization prompt.
  macosApplications,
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
    this.notes = '',
  });

  final String version;

  /// Release description from GitHub, shown before the user decides to update.
  final String notes;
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

  /// The macOS CPU architecture (`arm64` or `x86_64`) used to pick the right
  /// release asset. Null on platforms whose packages are architecture-neutral.
  Future<String?> macosArchitecture();
  Future<void> downloadAndInstall(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  });
  Future<String?> takeInstallResult();
  void dispose();
}
