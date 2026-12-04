import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/models/task_column.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_column_header.dart';

void main() {
  Project projectWithRows(int count) {
    final start = DateTime(2026, 1, 1);
    return Project(
      name: 'Large Gantt',
      tasks: List.generate(
        count,
        (i) => ProjectTask(
          id: i + 1,
          name: 'Task ${i + 1}',
          start: start.add(Duration(days: (i % 18) * 7)),
          finish: start.add(Duration(days: (i % 18) * 7 + 7)),
          dependencies: i == 0 ? const [] : [TaskDependency(id: i)],
        ),
      ),
    );
  }

  Widget view(
    Project project, {
    int? selectedId,
    double zoom = 1,
    bool dark = false,
    bool resources = false,
    Map<TaskColumn, double> widths = const {},
    List<ProjectTask>? tasks,
    ValueChanged<ProjectTask>? onSelect,
  }) => MaterialApp(
    theme: lensTheme(brightness: dark ? Brightness.dark : Brightness.light),
    home: Scaffold(
      body: GanttView(
        project: project,
        tasks: tasks ?? project.tasks,
        collapsed: const {},
        onToggle: (_) {},
        onSelect: onSelect ?? (_) {},
        critical: true,
        baseline: true,
        zoom: zoom,
        selectedId: selectedId,
        showResources: resources,
        columnWidths: widths,
      ),
    ),
  );

  DependencyPainter painter(WidgetTester tester) =>
      tester
              .widget<CustomPaint>(
                find.byKey(const ValueKey('gantt-dependency-viewport')),
              )
              .painter!
          as DependencyPainter;

  void checkAlignment(WidgetTester tester) {
    final tables = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('gantt-table-'),
    );
    expect(tables.evaluate().length, greaterThan(5));
    expect(tables.evaluate().length, lessThan(40));
    for (final element in tables.evaluate()) {
      final key = (element.widget.key! as ValueKey<String>).value;
      final id = key.substring('gantt-table-'.length);
      final table = tester.getRect(find.byKey(ValueKey(key)));
      final chart = tester.getRect(find.byKey(ValueKey('gantt-chart-$id')));
      expect(table.top, chart.top);
      expect(table.height, 34);
      expect(chart.height, 34);
      expect(table.right, chart.left);
    }
  }

  for (final count in [1000, 10000]) {
    testWidgets('$count Gantt rows stay lazy and horizontally aligned', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final project = projectWithRows(count);
      await tester.pumpWidget(view(project));
      await tester.pumpAndSettle();
      final listFinder = find.byKey(const ValueKey('gantt-task-list'));
      final list = tester.widget<ListView>(listFinder);
      expect(list.itemExtent, 34);
      expect(list.scrollCacheExtent, const ScrollCacheExtent.pixels(102));
      expect(find.text('Task $count'), findsNothing);
      checkAlignment(tester);
      final initial = painter(tester);
      final overlay = tester.getRect(
        find.byKey(const ValueKey('gantt-dependency-viewport')),
      );
      expect(overlay, const Rect.fromLTWH(0, 46, 1200, 604));
      final firstHeader = tester.getRect(find.byType(TaskColumnHeader).first);
      final horizontal = initial.horizontal;
      horizontal.jumpTo(300);
      list.controller!.jumpTo((count ~/ 2) * 34);
      await tester.pumpAndSettle();
      checkAlignment(tester);
      expect(identical(initial, painter(tester)), isTrue);
      expect(identical(initial.index, painter(tester).index), isTrue);
      expect(
        tester.getRect(find.byType(TaskColumnHeader).first).top,
        firstHeader.top,
      );
      expect(find.text('Task 1'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        view(
          project,
          selectedId: count ~/ 2 + 1,
          dark: true,
          resources: true,
          widths: const {TaskColumn.name: 350},
        ),
      );
      await tester.pumpAndSettle();
      expect(identical(initial.index, painter(tester).index), isTrue);
      final expectedOrigin =
          [
            TaskColumn.id,
            TaskColumn.name,
            TaskColumn.duration,
            TaskColumn.start,
            TaskColumn.finish,
            TaskColumn.predecessor,
            TaskColumn.resource,
          ].fold<double>(
            0,
            (sum, column) =>
                sum +
                (column == TaskColumn.name
                    ? 350
                    : column.defaultWidth(gantt: true)),
          );
      expect(painter(tester).chartOrigin, expectedOrigin);
      checkAlignment(tester);
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('Task $count'), findsOneWidget);
      checkAlignment(tester);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(view(project, zoom: 2));
      await tester.pumpAndSettle();
      expect(identical(initial.index, painter(tester).index), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('bars remain selectable and empty filtering leaves the header', (
    tester,
  ) async {
    final project = projectWithRows(20);
    ProjectTask? selected;
    await tester.pumpWidget(view(project, onSelect: (task) => selected = task));
    await tester.pumpAndSettle();
    final bar = find.descendant(
      of: find.byKey(const ValueKey('gantt-chart-1')),
      matching: find.byType(InkWell),
    );
    await tester.tap(bar);
    await tester.pumpAndSettle();
    expect(selected?.id, 1);
    await tester.pumpWidget(view(project, tasks: const []));
    await tester.pumpAndSettle();
    expect(find.text('没有符合筛选条件的任务'), findsOneWidget);
    expect(find.byType(TaskColumnHeader), findsNWidgets(6));
    expect(find.byKey(const ValueKey('gantt-task-list')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
