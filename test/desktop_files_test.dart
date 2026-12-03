import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/services/desktop_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const codec = StandardMethodCodec();

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.linux);
  tearDown(() {
    DesktopFiles().dispose();
    messenger.setMockMethodCallHandler(DesktopFiles.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'receives files queued before Flutter was ready, then later opens',
    () async {
      messenger.setMockMethodCallHandler(DesktopFiles.channel, (call) async {
        expect(call.method, 'ready');
        return ['/tmp/中文 项目.mpp'];
      });
      final opened = <String>[];
      final files = DesktopFiles();
      expect(await files.listen((paths) async => opened.addAll(paths)), [
        '/tmp/中文 项目.mpp',
      ]);
      await messenger.handlePlatformMessage(
        DesktopFiles.channel.name,
        codec.encodeMethodCall(
          const MethodCall('openFiles', ['/tmp/another.mpt']),
        ),
        (_) {},
      );
      expect(opened, ['/tmp/another.mpt']);
      files.dispose();
      await messenger.handlePlatformMessage(
        DesktopFiles.channel.name,
        codec.encodeMethodCall(
          const MethodCall('openFiles', ['/tmp/ignored.xml']),
        ),
        (_) {},
      );
      expect(opened, ['/tmp/another.mpt']);
    },
  );

  test('a runner without the Linux file channel still starts', () async {
    expect(await DesktopFiles().listen((_) async {}), isEmpty);
  });
}
