import 'mpp_writer_settings.dart';

Future<String> validateMppWriterFile(String path, MppWriterFile file) async =>
    throw const MppWriterSettingsException('当前平台不支持配置本地 MPP 写入组件。');
