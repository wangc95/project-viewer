import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/screens/welcome_screen.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/services/mpp_writer_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_updates.dart';

Future<void> _drop(Offset point, List<Uri> files) {
  final response = Completer<ByteData?>();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'desktop_drop',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('performOperation_linux', [
            files.join('\n'),
            [point.dx, point.dy],
          ]),
        ),
        response.complete,
      );
  return response.future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> launch(WidgetTester tester, {double width = 1200}) async {
    tester.view.physicalSize = Size(width, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settings(WidgetTester tester) async {
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('MPP 写入设置'), findsOneWidget);
  }

  testWidgets('welcome settings recall, cancel and clear the saved pair', (
    tester,
  ) async {
    const paths = MppWriterConfiguration(
      jarPath: '/组件 SDK.jar',
      licensePath: '/授权.lic',
    );
    await MppWriterSettings.save(paths);
    await launch(tester, width: 640);
    await settings(tester);
    expect(find.text(paths.jarPath), findsOneWidget);
    expect(find.text(paths.licensePath), findsOneWidget);
    await tester.tap(find.text('清除配置'));
    await tester.pumpAndSettle();
    expect(find.text(paths.jarPath), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    await settings(tester);
    expect(find.text(paths.jarPath), findsOneWidget);
    await tester.tap(find.text('清除配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('MPP 写入设置'), findsNothing);
    expect((await MppWriterSettings.load()).isEmpty, isTrue);
    await settings(tester);
    expect(find.text('未选择'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings drops never reach the welcome project target', (
    tester,
  ) async {
    await launch(tester);
    final projectTarget = find.descendant(
      of: find.byType(WelcomeScreen),
      matching: find.byType(DropTarget),
    );
    final point = tester.getCenter(projectTarget);
    final files = [Uri.file('/tmp/project.xml'), Uri.file('/tmp/other.xml')];
    await settings(tester);
    expect(tester.widget<DropTarget>(projectTarget).enable, isFalse);
    await _drop(point, files);
    await tester.pumpAndSettle();
    expect(find.textContaining('请仅拖入'), findsOneWidget);
    expect(find.text('请选择单个文件'), findsNothing);
    expect(find.byType(WorkspaceScreen), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.widget<DropTarget>(projectTarget).enable, isTrue);
    await _drop(point, files);
    await tester.pumpAndSettle();
    expect(find.text('请选择单个文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isLinux);

  final java = Platform.isWindows ? 'java.exe' : 'java';
  testWidgets('saved settings are used the next time a local MPP opens', (
    tester,
  ) async {
    await MppWriterSettings.save(
      const MppWriterConfiguration(
        jarPath: 'invalid-relative.jar',
        licensePath: 'invalid-relative.lic',
      ),
    );
    await launch(tester);
    final welcome = tester.widget<WelcomeScreen>(find.byType(WelcomeScreen));
    final file = File('test/fixtures/mpp/project2019.mpp');
    await tester.runAsync(
      () async => welcome.onDropWithPath!(
        await file.readAsBytes(),
        'project2019.mpp',
        file.absolute.path,
      ),
    );
    await tester.pumpAndSettle();
    final workspace = tester.widget<WorkspaceScreen>(
      find.byType(WorkspaceScreen),
    );
    expect(workspace.onTaskChange, isNull);
    expect(
      workspace.writeHint,
      allOf(contains('请选择本地'), contains('JAR'), contains('欢迎页设置')),
    );
    expect(tester.takeException(), isNull);
  }, skip: !File('build/mpp-parser/runtime/bin/$java').existsSync());
}
