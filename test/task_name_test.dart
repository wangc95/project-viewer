import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_name.dart';

void main() {
  const name = '这是一个很长的任务名称，需要完整查看项目范围、交付要求、接口依赖以及最终验收的全部说明';
  final summary = ProjectTask(
    id: 1,
    name: name,
    start: DateTime(2026, 1, 1),
    finish: DateTime(2026, 2, 1),
    summary: true,
  );

  testWidgets(
    'long task names are readable in both views without changing row heights',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1018);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: lensTheme(),
          home: WorkspaceScreen(
            project: Project(
              name: '长任务名称',
              tasks: [
                summary,
                ProjectTask(
                  id: 2,
                  name: '子任务',
                  start: summary.start,
                  finish: summary.finish,
                  level: 9,
                ),
              ],
            ),
            onHome: () {},
            onPick: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tooltip = find.descendant(
        of: find.byType(TaskName),
        matching: find.byTooltip(name),
      );
      expect(tooltip, findsOneWidget);
      final text = tester.widget<Text>(
        find.descendant(of: tooltip, matching: find.text(name)),
      );
      expect(text.maxLines, 1);
      expect(text.softWrap, isFalse);
      final before = tester.getTopLeft(find.text('子任务')).dy;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(tooltip));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(name), findsWidgets);
      expect(tester.getTopLeft(find.text('子任务')).dy, before);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      await tester.tap(find.text('任务表'));
      await tester.pumpAndSettle();
      expect(tooltip, findsOneWidget);
      expect(
        tester.widget<TaskTableView>(find.byType(TaskTableView)).dense,
        isFalse,
      );
      await tester.tap(find.text('紧凑'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TaskTableView>(find.byType(TaskTableView)).dense,
        isTrue,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(TaskName).first,
          matching: find.byIcon(Icons.expand_more_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('子任务'), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(TaskName),
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('子任务'), findsOneWidget);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.text('任务详情'), findsOneWidget);
      expect(find.text(name), findsWidgets);
      expect(find.byType(GanttView), findsNothing);
      expect(tester.takeException(), isNull);
      await mouse.removePointer();
    },
  );
}
