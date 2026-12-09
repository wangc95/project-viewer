import 'package:shared_preferences/shared_preferences.dart';

import 'mpp_writer_file_stub.dart'
    if (dart.library.io) 'mpp_writer_file_io.dart'
    as platform;

class MppWriterConfiguration {
  const MppWriterConfiguration({this.jarPath = '', this.licensePath = ''});

  final String jarPath, licensePath;

  bool get isEmpty => jarPath.isEmpty && licensePath.isEmpty;
}

enum MppWriterFile { jar, license }

class MppWriterSettingsException implements Exception {
  const MppWriterSettingsException(this.message);

  final String message;

  @override
  String toString() => message;
}

Future<String> validateMppWriterFile(String path, MppWriterFile file) =>
    platform.validateMppWriterFile(path, file);

abstract final class MppWriterSettings {
  static const _key = 'mpp_writer_paths_v1';

  static Future<MppWriterConfiguration> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final paths = preferences.get(_key);
      if (paths is! List ||
          paths.length != 2 ||
          paths[0] is! String ||
          paths[1] is! String) {
        return const MppWriterConfiguration();
      }
      return MppWriterConfiguration(
        jarPath: paths[0] as String,
        licensePath: paths[1] as String,
      );
    } catch (_) {
      throw const MppWriterSettingsException('无法读取本地 MPP 写入配置。');
    }
  }

  static Future<void> save(MppWriterConfiguration configuration) async {
    if (!configuration.isEmpty &&
        (configuration.jarPath.isEmpty || configuration.licensePath.isEmpty)) {
      throw const MppWriterSettingsException('请选择 JAR 文件和许可证文件，或清除配置。');
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = configuration.isEmpty
          ? await preferences.remove(_key)
          : await preferences.setStringList(_key, [
              configuration.jarPath,
              configuration.licensePath,
            ]);
      if (saved) return;
    } catch (_) {
      // The plugin may have already updated its in-memory cache.
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.reload();
    } catch (_) {
      // The storage failure takes precedence over a cache reload failure.
    }
    throw const MppWriterSettingsException('无法保存配置，请检查应用的本地存储权限。');
  }
}
