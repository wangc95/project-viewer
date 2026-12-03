import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/widgets/window_controls.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('projectviewer/window');

  testWidgets('Linux app header exposes native window controls', (
    tester,
  ) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'isMaximized' => false,
        'toggleMaximize' => true,
        _ => null,
      };
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1440, 1018);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });

    await tester.pumpWidget(const ProjectViewerApp());
    await tester.pumpAndSettle();

    expect(find.byType(WindowControls), findsOneWidget);
    expect(find.text('ProjectViewer'), findsOneWidget);
    await tester.tap(find.byTooltip('最小化'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('最大化'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    expect(
      calls,
      containsAll(['isMaximized', 'minimize', 'toggleMaximize', 'close']),
    );
  });
}
