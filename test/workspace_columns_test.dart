import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/models/task_column.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_column_header.dart';

void main() {
  testWidgets('filters share across views while widths remain independent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1018);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final parent = ProjectTask(
      id: 1,
      name: '阶段',
      start: DateTime(2026, 1, 1),
      finish: DateTime(2026, 2, 1),
      summary: true,
    );
    final leaf = ProjectTask(
      id: 2,
      name: 'Alpha',
      start: parent.start,
      finish: parent.finish,
      level: 2,
      notes: 'review',
      progress: 45,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: WorkspaceScreen(
          project: Project(name: 'columns', tasks: [parent, leaf]),
          onHome: () {},
          onPick: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('甘特图'));
    await tester.pumpAndSettle();
    GanttView gantt() => tester.widget<GanttView>(find.byType(GanttView));
    final initial = gantt().tasks;
    gantt().onColumnWidthChanged!(TaskColumn.name, 400);
    await tester.pumpAndSettle();
    expect(identical(gantt().tasks, initial), isTrue);
    expect(gantt().columnWidths[TaskColumn.name], 400);
    gantt().onColumnFilterChanged!(
      TaskColumn.name,
      const ColumnFilter(text: 'Alpha'),
    );
    await tester.pumpAndSettle();
    expect(gantt().tasks, [parent, leaf]);
    expect(find.text('任务名称筛选'), findsOneWidget);
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    TaskTableView table() =>
        tester.widget<TaskTableView>(find.byType(TaskTableView));
    expect(table().columnFilters[TaskColumn.name]?.text, 'Alpha');
    expect(table().columnWidths[TaskColumn.name], isNull);
    final filtered = table().tasks;
    table().onColumnWidthChanged!(TaskColumn.name, 500);
    await tester.pumpAndSettle();
    expect(identical(table().tasks, filtered), isTrue);
    table().onColumnFilterChanged!(
      TaskColumn.notes,
      const ColumnFilter(text: 'review'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('甘特图'));
    await tester.pumpAndSettle();
    expect(gantt().columnWidths[TaskColumn.name], 400);
    expect(gantt().columnFilters[TaskColumn.notes]?.text, 'review');
    expect(find.text('备注筛选'), findsOneWidget);
    await tester.tap(find.text('备注筛选'));
    await tester.pumpAndSettle();
    expect(gantt().columnFilters.containsKey(TaskColumn.notes), isFalse);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(gantt().columnFilters, isEmpty);
    expect(gantt().columnWidths[TaskColumn.name], 400);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all table headers apply filters through their popup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1018);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final task = ProjectTask(
      id: 12,
      name: 'Alpha',
      start: DateTime(2026, 1, 2),
      finish: DateTime(2026, 2, 3),
      progress: 45,
      durationDays: 3,
      predecessor: '2',
      notes: 'review',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: WorkspaceScreen(
          project: Project(name: 'popups', tasks: [task]),
          onHome: () {},
          onPick: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    for (final entry in {
      TaskColumn.id: '12',
      TaskColumn.name: 'Alpha',
      TaskColumn.duration: '3 天',
      TaskColumn.start: '2026-01-02',
      TaskColumn.finish: '2026-02-03',
      TaskColumn.predecessor: '2',
      TaskColumn.progress: '45',
      TaskColumn.notes: 'review',
    }.entries) {
      final header = find.byWidgetPredicate(
        (widget) => widget is TaskColumnHeader && widget.column == entry.key,
      );
      await tester.tap(header);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(ValueKey(entry.key.isDate ? 'filter-lower' : 'filter-text')),
        entry.value,
      );
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      final table = tester.widget<TaskTableView>(find.byType(TaskTableView));
      expect(
        entry.key.isDate
            ? table.columnFilters[entry.key]?.lower
            : table.columnFilters[entry.key]?.text,
        entry.value,
      );
      expect(table.tasks, [task]);
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
}
