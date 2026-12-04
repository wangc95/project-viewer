import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/models/task_column.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_column_header.dart';
import 'package:project_viewer/widgets/task_name.dart';

void main() {
  final task = ProjectTask(
    id: 7,
    name: '很长的任务名称，用来验证可调整列宽的任务表',
    start: DateTime(2026, 1, 1),
    finish: DateTime(2026, 2, 1),
    resource: '王晨、李明',
    notes: '任务备注内容',
    predecessor: '2, 3',
    progress: 100,
    level: 9,
    summary: true,
    critical: true,
  );

  Future<void> mount(
    WidgetTester tester, {
    double viewport = 1800,
    List<ProjectTask>? tasks,
    Map<TaskColumn, double> widths = const {},
    Map<TaskColumn, ColumnFilter> filters = const {},
    bool showResources = true,
    bool showNotes = true,
    bool dense = false,
    int? selectedId,
    bool collapsed = false,
    ValueChanged<ProjectTask>? onToggle,
    ValueChanged<ProjectTask>? onSelect,
    void Function(TaskColumn, ColumnFilter?)? onFilterChanged,
    void Function(TaskColumn, double?)? onWidthChanged,
    ValueChanged<String?>? onResourceFilterChanged,
  }) async {
    tester.view.physicalSize = Size(viewport, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: Scaffold(
          body: TaskTableView(
            tasks: tasks ?? [task],
            collapsed: collapsed ? {task.id} : {},
            onToggle: onToggle ?? (_) {},
            onSelect: onSelect ?? (_) {},
            selectedId: selectedId,
            columnWidths: widths,
            columnFilters: filters,
            onColumnFilterChanged: onFilterChanged,
            onColumnWidthChanged: onWidthChanged,
            resourceOptions: const ['王晨', '李明'],
            resourceFilter: '王晨',
            onResourceFilterChanged: onResourceFilterChanged,
            showResources: showResources,
            showNotes: showNotes,
            dense: dense,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder header(TaskColumn column) => find.byWidgetPredicate(
    (widget) => widget is TaskColumnHeader && widget.column == column,
  );

  Finder row() => find
      .descendant(of: find.byType(ListView), matching: find.byType(Row))
      .first;

  ScrollController horizontal(WidgetTester tester) => tester
      .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
      .controller!;

  testWidgets('all ten headers and row cells use the same custom widths', (
    tester,
  ) async {
    final widths = {
      for (final column in TaskColumn.values)
        column: column.defaultWidth() + column.index * 8,
    };
    await mount(tester, widths: widths);

    expect(find.byType(TaskColumnHeader), findsNWidgets(10));
    final children = tester.widget<Row>(row()).children;
    expect(children, hasLength(11));
    for (final column in TaskColumn.values) {
      final headerFinder = header(column);
      final cellFinder = find.byWidget(children[column.index]);
      expect(tester.getSize(headerFinder).width, widths[column]);
      expect(tester.getSize(cellFinder).width, widths[column]);
      expect(
        tester.getTopLeft(headerFinder).dx,
        tester.getTopLeft(cellFinder).dx,
      );
    }
    final total = widths.values.fold(0.0, (sum, width) => sum + width);
    expect(tester.getSize(find.byWidget(children.last)).width, 1800 - total);
    expect(horizontal(tester).position.maxScrollExtent, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hiding resource and notes removes both headers and row cells', (
    tester,
  ) async {
    await mount(tester, showResources: false, showNotes: false);

    final visible = TaskColumn.values
        .where(
          (column) =>
              column != TaskColumn.resource && column != TaskColumn.notes,
        )
        .toList();
    expect(find.byType(TaskColumnHeader), findsNWidgets(8));
    expect(header(TaskColumn.resource), findsNothing);
    expect(header(TaskColumn.notes), findsNothing);
    expect(find.text(task.resource), findsNothing);
    expect(find.text('已完成 · ${task.duration}'), findsNothing);
    final children = tester.widget<Row>(row()).children;
    expect(children, hasLength(visible.length + 1));
    for (var index = 0; index < visible.length; index++) {
      expect(
        tester.getSize(find.byWidget(children[index])).width,
        visible[index].defaultWidth(),
      );
    }
    final total = visible.fold(
      0.0,
      (sum, column) => sum + column.defaultWidth(),
    );
    expect(tester.getSize(find.byWidget(children.last)).width, 1800 - total);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each optional column can be hidden independently', (
    tester,
  ) async {
    await mount(tester, showResources: false);
    expect(header(TaskColumn.resource), findsNothing);
    expect(header(TaskColumn.notes), findsOneWidget);
    expect(find.text('已完成 · ${task.duration}'), findsOneWidget);
    expect(tester.widget<Row>(row()).children, hasLength(10));

    await mount(tester, showNotes: false);
    expect(header(TaskColumn.resource), findsOneWidget);
    expect(header(TaskColumn.notes), findsNothing);
    expect(find.text(task.resource), findsOneWidget);
    expect(tester.widget<Row>(row()).children, hasLength(10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('small viewports scroll horizontally without changing widths', (
    tester,
  ) async {
    final widths = {TaskColumn.notes: 310.0, TaskColumn.name: 280.0};
    await mount(tester, viewport: 600, widths: widths);
    final total = TaskColumn.values.fold(
      0.0,
      (sum, column) => sum + (widths[column] ?? column.defaultWidth()),
    );
    final controller = horizontal(tester);
    expect(controller.position.maxScrollExtent, total - 600);
    expect(tester.widget<Row>(row()).children, hasLength(10));
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(header(TaskColumn.notes)).dx, 600 - 310);
    expect(tester.getSize(header(TaskColumn.notes)).width, 310);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'dragged widths survive spare viewport space and reset on double tap',
    (tester) async {
      final events = <(TaskColumn, double?)>[];
      void onWidthChanged(TaskColumn column, double? width) {
        events.add((column, width));
      }

      await mount(tester, onWidthChanged: onWidthChanged);
      final resize = find.byKey(const ValueKey('resize-notes'));
      await tester.drag(resize, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(events, isNotEmpty);
      expect(events.last.$1, TaskColumn.notes);
      final resizedWidth = events.last.$2!;
      expect(resizedWidth, greaterThan(TaskColumn.notes.defaultWidth()));

      await mount(
        tester,
        widths: {TaskColumn.notes: resizedWidth},
        onWidthChanged: onWidthChanged,
      );
      expect(tester.getSize(header(TaskColumn.notes)).width, resizedWidth);
      final children = tester.widget<Row>(row()).children;
      expect(
        tester.getSize(find.byWidget(children[TaskColumn.notes.index])).width,
        resizedWidth,
      );
      expect(horizontal(tester).position.maxScrollExtent, 0);
      await tester.tap(resize);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(resize);
      await tester.pumpAndSettle();
      expect(events.last, (TaskColumn.notes, null));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow columns clamp at minima without overflowing deep tasks', (
    tester,
  ) async {
    await mount(
      tester,
      widths: {for (final column in TaskColumn.values) column: 1},
    );
    for (final column in TaskColumn.values) {
      expect(tester.getSize(header(column)).width, column.minWidth);
    }
    expect(tester.widget<TaskName>(find.byType(TaskName)).indent, isTrue);
    expect(find.byType(ProgressTrack), findsOneWidget);
    expect(find.text(task.resource), findsOneWidget);
    expect(find.byIcon(Icons.local_fire_department_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-finite overrides fall back to defaults', (tester) async {
    await mount(
      tester,
      widths: {
        TaskColumn.name: double.nan,
        TaskColumn.notes: double.infinity,
        TaskColumn.progress: double.negativeInfinity,
      },
    );
    for (final column in TaskColumn.values) {
      expect(tester.getSize(header(column)).width, column.defaultWidth());
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('headers forward filters widths and legacy resource state', (
    tester,
  ) async {
    const filter = ColumnFilter(text: '任务');
    final filterEvents = <(TaskColumn, ColumnFilter?)>[];
    final widthEvents = <(TaskColumn, double?)>[];
    final resourceEvents = <String?>[];
    await mount(
      tester,
      filters: const {TaskColumn.name: filter},
      onFilterChanged: (column, value) => filterEvents.add((column, value)),
      onWidthChanged: (column, value) => widthEvents.add((column, value)),
      onResourceFilterChanged: resourceEvents.add,
    );
    for (final column in TaskColumn.values) {
      final widget = tester.widget<TaskColumnHeader>(header(column));
      expect(widget.filter, column == TaskColumn.name ? filter : null);
      expect(widget.resources, ['王晨', '李明']);
      expect(widget.resourceFilter, '王晨');
      widget.onFilterChanged?.call(filter);
      widget.onFilterChanged?.call(null);
      widget.onWidthChanged?.call(222);
      widget.onWidthChanged?.call(null);
      expect(filterEvents[filterEvents.length - 2], (column, filter));
      expect(filterEvents.last, (column, null));
      expect(widthEvents[widthEvents.length - 2], (column, 222.0));
      expect(widthEvents.last, (column, null));
    }
    tester
        .widget<TaskColumnHeader>(header(TaskColumn.resource))
        .onResourceFilterChanged
        ?.call('李明');
    expect(resourceEvents, ['李明']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'row heights names selection collapse progress and notes remain',
    (tester) async {
      final selected = <ProjectTask>[];
      final toggled = <ProjectTask>[];
      await mount(tester, onSelect: selected.add, onToggle: toggled.add);
      expect(
        tester
            .getSize(
              find.ancestor(of: row(), matching: find.byType(Material)).first,
            )
            .height,
        40,
      );
      expect(find.byTooltip(task.name), findsOneWidget);
      expect(find.byType(ProgressTrack), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('已完成 · ${task.duration}'), findsOneWidget);
      await tester.tap(find.text(task.name));
      expect(selected, [task]);
      await tester.tap(find.byIcon(Icons.expand_more_rounded));
      expect(toggled, [task]);

      await mount(tester, dense: true, collapsed: true, selectedId: task.id);
      expect(
        tester
            .getSize(
              find.ancestor(of: row(), matching: find.byType(Material)).first,
            )
            .height,
        32,
      );
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      final materials = find.ancestor(
        of: row(),
        matching: find.byType(Material),
      );
      expect(
        tester.widget<Material>(materials.first).color,
        LensColors.of(tester.element(row())).lavender,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaf notes and empty-table headers remain available', (
    tester,
  ) async {
    final leaf = ProjectTask(
      id: 8,
      name: '普通任务',
      start: task.start,
      finish: task.finish,
      notes: '独立任务备注',
      milestone: true,
    );
    await mount(tester, tasks: [leaf]);
    expect(find.text(leaf.notes), findsOneWidget);
    expect(find.byIcon(Icons.diamond_outlined), findsNWidgets(2));
    await mount(tester, tasks: []);
    expect(find.byType(TaskColumnHeader), findsNWidgets(10));
    expect(find.text('没有符合筛选条件的任务'), findsOneWidget);
    expect(find.byType(ListView), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
