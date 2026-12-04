import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/services/app_updates.dart';

UpdateController createTestUpdateController() {
  final controller = UpdateController(service: _NoIoUpdateService());
  addTearDown(controller.dispose);
  return controller;
}

class _NoIoUpdateService implements UpdateService {
  @override
  bool get supported => false;

  @override
  Future<String> currentVersion() async => '0.0.3';

  @override
  Future<UpdateRelease?> check(String currentVersion) async => null;

  @override
  Future<void> install(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) async {
    throw UnsupportedError('Updates are disabled in general UI tests.');
  }

  @override
  Future<String?> takeInstallResult() async => null;

  @override
  void dispose() {}
}
