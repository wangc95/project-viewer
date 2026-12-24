import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/screens/welcome_screen.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/services/project_importer.dart';
import 'package:project_viewer/widgets/design_system.dart';

import 'support/app_updates.dart';

void main() {
  testWidgets('welcome file import opens the actual MPP workspace', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1018);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();
    final welcome = tester.widget<WelcomeScreen>(find.byType(WelcomeScreen));
    await tester.runAsync(
      () async => welcome.onDrop(
        await File('test/fixtures/mpp/resources.mpp').readAsBytes(),
        '我的资源项目.mpp',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的资源项目.mpp'), findsOneWidget);
    expect(find.text('Task A'), findsOneWidget);
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !File('build/mpp-parser/runtime/bin/java').existsSync());

  testWidgets(
    'real imported MPP populates Gantt, baseline, table and details',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1018);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final project = await tester.runAsync(
        () async => ProjectImporter.read(
          await File('test/fixtures/mpp/baseline.mpp').readAsBytes(),
          '基线项目.mpp',
        ),
      );
      expect(project, isNotNull);
      await tester.pumpWidget(
        MaterialApp(
          theme: lensTheme(),
          home: WorkspaceScreen(
            project: project!,
            onHome: () {},
            onPick: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('基线项目.mpp'), findsOneWidget);
      expect(find.text('Base Task'), findsOneWidget);
      expect(find.byType(TaskTableView), findsOneWidget);
      expect(find.text('3 天'), findsWidgets);
      expect(find.text('Wade Golden'), findsWidgets);
      await tester.tap(find.text('甘特图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('基线对比'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('任务表'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Subtask 1').first);
      await tester.pumpAndSettle();
      expect(find.text('任务详情'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !File('build/mpp-parser/runtime/bin/java').existsSync(),
  );
}
