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

  /// True while edits are cached in a temporary draft beside the document.
  bool get hasUnsavedChanges;

  /// Applies a task change for the workspace. Simple edits are cached locally
  /// in the temporary draft log for immediate UI updates; structural edits are
  /// verified through the native writer.
  Future<MppSaveResult> applyTask(MppTaskChange change);

  /// Applies a resource change for the workspace.
  Future<MppSaveResult> applyResource(MppResourceChange change);

  /// Applies a change to the temporary draft without modifying the original.
  Future<MppSaveResult> save(MppTaskChange change);

  /// Applies a resource change to the temporary draft without modifying the original.
  Future<MppSaveResult> saveResource(MppResourceChange change);

  /// Writes the cached draft over the original document and clears the draft.
  /// Returns null when there is nothing to save.
  Future<MppSaveResult?> commit();

  /// Deletes the temporary draft, leaving the original document untouched.
  Future<void> discard();
}
