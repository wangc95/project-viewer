import '../models/mpp_resource_change.dart';
import '../models/mpp_task_change.dart';
import '../models/project.dart';
import 'mpp_edit_stub.dart' if (dart.library.io) 'mpp_edit_io.dart' as platform;
import 'mpp_writer_settings.dart';

class MppWriteException implements Exception {
  const MppWriteException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MppSaveResult {
  const MppSaveResult({required this.project, required this.sizeBytes});

  final Project project;
  final int sizeBytes;
}

/// An opened .mpp and the exact revision seen by the user.
abstract class MppEditSession {
  static Future<MppEditSession> open(
    String path,
    Project project,
    String sha256, {
    MppWriterConfiguration configuration = const MppWriterConfiguration(),
  }) => platform.openMppForEdit(
    path,
    project,
    sha256,
    configuration: configuration,
  );

  Future<MppSaveResult> save(MppTaskChange change);
  Future<MppSaveResult> saveResource(MppResourceChange change);
}
