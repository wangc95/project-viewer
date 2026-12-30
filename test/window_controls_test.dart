import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/window_controls.dart';

import 'support/app_updates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('projectviewer/window');

  testWidgets('Linux window corners follow native expanded state', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'isExpanded' ? true : null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: WindowFrame(child: ColoredBox(color: Colors.white)),
      ),
    );
    await tester.pumpAndSettle();

    BorderRadiusGeometry radius() => tester
        .widget<ClipRRect>(
          find.descendant(
            of: find.byType(WindowFrame),
            matching: find.byType(ClipRRect),
          ),
        )
        .borderRadius;
    expect(radius(), BorderRadius.zero);
    expect(find.byKey(const ValueKey('window-resize-topLeft')), findsNothing);

    Future<void> notifyExpanded(bool value) async {
      final complete = Completer<void>();
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('expandedChanged', value),
        ),
        (_) => complete.complete(),
      );
      await complete.future;
      await tester.pumpAndSettle();
    }

    await notifyExpanded(false);
    expect(radius(), BorderRadius.circular(12));
    expect(find.byKey(const ValueKey('window-resize-topLeft')), findsOneWidget);
    await notifyExpanded(true);
    expect(radius(), BorderRadius.zero);
    expect(find.byKey(const ValueKey('window-resize-topLeft')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
    testWidgets('$platform corners resize only on primary pointer down', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'isExpanded' ? false : null;
      });
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: WindowFrame(child: ColoredBox(color: Colors.white)),
        ),
      );
      await tester.pumpAndSettle();

      for (final corner in [
        'topLeft',
        'topRight',
        'bottomLeft',
        'bottomRight',
      ]) {
        final handle = find.byKey(ValueKey('window-resize-$corner'));
        final region = tester.widget<MouseRegion>(
          find.ancestor(of: handle, matching: find.byType(MouseRegion)).first,
        );
        expect(
          region.cursor,
          corner == 'topLeft' || corner == 'bottomRight'
              ? SystemMouseCursors.resizeUpLeftDownRight
              : SystemMouseCursors.resizeUpRightDownLeft,
        );
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.down(tester.getCenter(handle));
        await tester.pump();
        expect(calls.last.method, 'startResize');
        expect(calls.last.arguments, corner);
        await pointer.up();
        await pointer.removePointer();
      }

      final resizeCount = calls
          .where((call) => call.method == 'startResize')
          .length;
      final secondary = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await secondary.down(
        tester.getCenter(
          find.byKey(const ValueKey('window-resize-bottomRight')),
        ),
      );
      await tester.pump();
      expect(
        calls.where((call) => call.method == 'startResize').length,
        resizeCount,
      );
      await secondary.up();
      await secondary.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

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
    tester.view.physicalSize = const Size(1200, 760);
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

    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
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

  testWidgets('workspace close button delegates to close confirmation', (
    tester,
  ) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return call.method == 'isMaximized' ? false : null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(1200, 760);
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
    var closeRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceScreen(
          project: Project.demo(),
          onHome: () {},
          onPick: () {},
          showWindowControls: true,
          onCloseWindow: () => closeRequests++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(closeRequests, 1);
    expect(calls, isNot(contains('close')));
  });
}
