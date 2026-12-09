import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:project_viewer/services/mpp_writer_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('stores just the two paths and can clear them together', () async {
    const configuration = MppWriterConfiguration(
      jarPath: '/sdk/Java 组件.JAR',
      licensePath: '/sdk/授权.lic',
    );
    final preferences = await SharedPreferences.getInstance();
    expect((await MppWriterSettings.load()).isEmpty, isTrue);
    await MppWriterSettings.save(configuration);
    await preferences.reload();
    final saved = await MppWriterSettings.load();
    expect(saved.jarPath, configuration.jarPath);
    expect(saved.licensePath, configuration.licensePath);
    expect(preferences.getKeys(), hasLength(1));
    expect(preferences.get(preferences.getKeys().single), [
      configuration.jarPath,
      configuration.licensePath,
    ]);

    await expectLater(
      MppWriterSettings.save(
        MppWriterConfiguration(jarPath: configuration.jarPath),
      ),
      throwsA(isA<MppWriterSettingsException>()),
    );
    expect(
      (await MppWriterSettings.load()).licensePath,
      configuration.licensePath,
    );
    await MppWriterSettings.save(const MppWriterConfiguration());
    await preferences.reload();
    expect((await MppWriterSettings.load()).isEmpty, isTrue);
    expect(preferences.getKeys(), isEmpty);
  });

  test(
    'validates readable local paths without inspecting file contents',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'projectviewer-settings-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final jar = await File(p.join(temp.path, '组件 library.JAR'))
          .writeAsString('test data');
      final license = await File(p.join(temp.path, '本地 授权.LiC'))
          .writeAsString('test data');
      final directory = await Directory(p.join(temp.path, 'folder.jar'))
          .create();
      final empty = await File(p.join(temp.path, 'empty.lic')).create();
      final separator = Platform.isWindows ? ';' : ':';
      final invalidJar = p.join(temp.path, 'part${separator}sdk.jar');
      final validationError = throwsA(isA<MppWriterSettingsException>());

      expect(
        await validateMppWriterFile(jar.path, MppWriterFile.jar),
        jar.path,
      );
      expect(
        await validateMppWriterFile(license.path, MppWriterFile.license),
        license.path,
      );
      await expectLater(
        validateMppWriterFile(license.path, MppWriterFile.jar),
        validationError,
      );
      await expectLater(
        validateMppWriterFile(directory.path, MppWriterFile.jar),
        validationError,
      );
      await expectLater(
        validateMppWriterFile('relative.jar', MppWriterFile.jar),
        validationError,
      );
      await expectLater(
        validateMppWriterFile(
          'https://example.org/test.jar',
          MppWriterFile.jar,
        ),
        validationError,
      );
      await expectLater(
        validateMppWriterFile(invalidJar, MppWriterFile.jar),
        validationError,
      );
      await expectLater(
        validateMppWriterFile(empty.path, MppWriterFile.license),
        validationError,
      );
      await license.delete();
      await expectLater(
        validateMppWriterFile(license.path, MppWriterFile.license),
        validationError,
      );
    },
  );
}
