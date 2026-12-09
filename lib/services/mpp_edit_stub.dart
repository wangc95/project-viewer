import '../models/project.dart';
import 'mpp_edit_session.dart';
import 'mpp_writer_settings.dart';

Future<MppEditSession> openMppForEdit(
  String path,
  Project project,
  String sha256, {
  required MppWriterConfiguration configuration,
}) async => throw const MppWriteException('浏览器版不支持写回 MPP 文件。');
