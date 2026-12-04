import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/resource_filter_header.dart';

void main() {
  ProjectTask task(
    int id,
    String resource, {
    bool summary = false,
    int progress = 0,
  }) => ProjectTask(
    id: id,
    name: '任务 $id',
    start: DateTime(2026, 1, 1),
    finish: DateTime(2026, 1, 8),
    level: summary ? 1 : 2,
    summary: summary,
    progress: progress,
    resource: resource,
  );

  Future<void> openWorkspace(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 1018);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: WorkspaceScreen(
          project: Project(
            name: '资源筛选测试',
            tasks: [
              task(1, '', summary: true),
              task(2, '李娜'),
              task(3, '李娜、王磊', progress: 100),
              task(4, '李娜娜'),
              task(5, '  '),
            ],
          ),
          onHome: () {},
          onPick: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<int> visibleIds(WidgetTester tester) {
    final gantt = find.byType(GanttView);
    final tasks = gantt.evaluate().isNotEmpty
        ? tester.widget<GanttView>(gantt).tasks
        : tester.widget<TaskTableView>(find.byType(TaskTableView)).tasks;
    return tasks.map((task) => task.id).toList();
  }

  Future<void> choose(WidgetTester tester, String name) async {
    await tester.tap(find.byType(ResourceFilterHeader));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(
        of: find.text(name),
        matching: find.byType(CheckedPopupMenuItem<int>),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  test('resource names are trimmed, split and deduplicated', () {
    expect(task(1, ' 李娜 、王磊、李娜、、 ').resourceNames, ['李娜', '王磊']);
    expect(task(1, '   ').resourceNames, isEmpty);
  });

  testWidgets('resource headers share exact filtering across views', (
    tester,
  ) async {
    await openWorkspace(tester);
    await tester.tap(find.byTooltip('折叠所有阶段'));
    await tester.pumpAndSettle();
    expect(visibleIds(tester), [1]);

    await choose(tester, '李娜');
    expect(visibleIds(tester), [1, 2, 3]);
    expect(find.byTooltip('筛选资源：李娜'), findsOneWidget);
    expect(find.byIcon(Icons.filter_alt), findsOneWidget);
    expect(
      tester
          .widget<ResourceFilterHeader>(find.byType(ResourceFilterHeader))
          .resources,
      ['李娜', '李娜娜', '王磊'],
    );

    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    expect(visibleIds(tester), [1, 2, 3]);
    expect(find.byTooltip('筛选资源名称：李娜'), findsOneWidget);
    await choose(tester, '王磊');
    expect(visibleIds(tester), [1, 3]);

    await tester.tap(find.byTooltip('筛选任务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未开始'));
    await tester.pumpAndSettle();
    expect(visibleIds(tester), isEmpty);
    expect(find.byType(ResourceFilterHeader), findsOneWidget);

    await tester.tap(find.text('甘特图'));
    await tester.pumpAndSettle();
    expect(visibleIds(tester), isEmpty);
    expect(find.byType(ResourceFilterHeader), findsOneWidget);
    expect(find.text('没有符合筛选条件的任务'), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(visibleIds(tester), [1]);
    expect(find.byTooltip('筛选资源：全部资源'), findsOneWidget);
    expect(find.text('清除筛选'), findsNothing);
  });

  testWidgets('unassigned and all resources compose with search', (
    tester,
  ) async {
    await openWorkspace(tester);
    await choose(tester, '未分配');
    expect(visibleIds(tester), [1, 5]);
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '任务 2');
    await tester.pumpAndSettle();
    expect(visibleIds(tester), isEmpty);
    await choose(tester, '全部资源');
    expect(visibleIds(tester), [1, 2]);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(visibleIds(tester), [1, 2, 3, 4, 5]);
    expect(tester.takeException(), isNull);
  });
}
