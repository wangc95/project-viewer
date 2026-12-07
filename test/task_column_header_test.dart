import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/task_column.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/resource_filter_header.dart';
import 'package:project_viewer/widgets/task_column_header.dart';

Future<void> mountHeader(
  WidgetTester tester, {
  TaskColumn column = TaskColumn.name,
  double width = 250,
  ColumnFilter? filter,
  ValueChanged<ColumnFilter?>? onFilterChanged,
  ValueChanged<double?>? onWidthChanged,
  List<String> resources = const [],
  ValueChanged<String?>? onResourceFilterChanged,
  Alignment alignment = Alignment.topLeft,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('en', 'US'), Locale('zh', 'CN')],
      theme: lensTheme(),
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Align(
          alignment: alignment,
          child: TaskColumnHeader(
            column: column,
            width: width,
            filter: filter,
            onFilterChanged: onFilterChanged,
            onWidthChanged: onWidthChanged,
            resources: resources,
            onResourceFilterChanged: onResourceFilterChanged,
          ),
        ),
      ),
    ),
  );
}

Future<void> openFilter(WidgetTester tester) async {
  await tester.tap(find.byType(TaskColumnHeader));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'drafts apply only after popup removal; cancel and clear differ',
    (tester) async {
      final changes = <ColumnFilter?>[];
      await mountHeader(
        tester,
        onFilterChanged: (filter) {
          expect(find.byType(TextField), findsNothing);
          changes.add(filter);
        },
      );
      await openFilter(tester);
      await tester.enterText(find.byKey(const ValueKey('filter-text')), '草稿');
      expect(changes, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);

      await openFilter(tester);
      await tester.tap(find.text('等于'));
      await tester.enterText(find.byKey(const ValueKey('filter-text')), '任务名称');
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(changes, [
        const ColumnFilter(operator: ColumnFilterOperator.equals, text: '任务名称'),
      ]);

      await openFilter(tester);
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
      expect(changes.last, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ID ranges reject invalid numbers and reversed bounds', (
    tester,
  ) async {
    ColumnFilter? selected;
    await mountHeader(
      tester,
      column: TaskColumn.id,
      width: 48,
      onFilterChanged: (value) => selected = value,
    );
    await openFilter(tester);
    await tester.tap(find.text('范围'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('filter-lower')), 'abc');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效的非负整数 ID。'), findsOneWidget);
    expect(selected, isNull);
    await tester.enterText(find.byKey(const ValueKey('filter-lower')), '9');
    await tester.enterText(find.byKey(const ValueKey('filter-upper')), '2');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('范围下限不能大于上限。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('filter-upper')), '10');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(
      selected,
      const ColumnFilter(
        operator: ColumnFilterOperator.range,
        lower: '9',
        upper: '10',
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('date ranges require strict real dates and ordered boundaries', (
    tester,
  ) async {
    ColumnFilter? selected;
    await mountHeader(
      tester,
      column: TaskColumn.start,
      width: 100,
      onFilterChanged: (value) => selected = value,
    );
    await openFilter(tester);
    expect(find.text('范围'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('filter-lower')),
      '2026-02-30',
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效日期，格式为 YYYY-MM-DD。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('filter-lower')),
      '2026-03-02',
    );
    await tester.enterText(
      find.byKey(const ValueKey('filter-upper')),
      '2026-03-01',
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('范围起始日期不能晚于结束日期。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('filter-upper')),
      '2026-03-02',
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(
      selected,
      const ColumnFilter(
        operator: ColumnFilterOperator.range,
        lower: '2026-03-02',
        upper: '2026-03-02',
      ),
    );
    expect(tester.takeException(), isNull);
  });

  for (final column in [TaskColumn.start, TaskColumn.finish]) {
    testWidgets('${column.name} calendar range fills a draft before applying', (
      tester,
    ) async {
      final changes = <ColumnFilter?>[];
      await mountHeader(
        tester,
        column: column,
        width: 120,
        filter: const ColumnFilter(
          operator: ColumnFilterOperator.range,
          lower: '2026-03-02',
          upper: '2026-03-04',
        ),
        onFilterChanged: changes.add,
      );
      await openFilter(tester);
      await tester.tap(find.text('选择日期范围'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DateRangePickerDialog>(find.byType(DateRangePickerDialog))
            .initialDateRange,
        DateTimeRange(start: DateTime(2026, 3, 2), end: DateTime(2026, 3, 4)),
      );
      await tester.tap(find.text('10').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('14').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('filter-lower')))
            .controller!
            .text,
        '2026-03-10',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('filter-upper')))
            .controller!
            .text,
        '2026-03-14',
      );
      await tester.tap(find.text('选择日期范围'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DateRangePickerDialog>(find.byType(DateRangePickerDialog))
            .initialDateRange,
        DateTimeRange(start: DateTime(2026, 3, 10), end: DateTime(2026, 3, 14)),
      );
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(changes, [
        const ColumnFilter(
          operator: ColumnFilterOperator.range,
          lower: '2026-03-10',
          upper: '2026-03-14',
        ),
      ]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'calendar cancellation preserves open, invalid and reversed drafts',
    (tester) async {
      final changes = <ColumnFilter?>[];
      await mountHeader(
        tester,
        column: TaskColumn.start,
        onFilterChanged: changes.add,
      );
      await openFilter(tester);
      for (final bounds in [
        ('', ''),
        ('2026-03-02', ''),
        ('', '2026-03-04'),
        ('2026-02-30', 'bad-date'),
        ('2026-03-04', '2026-03-02'),
      ]) {
        await tester.enterText(
          find.byKey(const ValueKey('filter-lower')),
          bounds.$1,
        );
        await tester.enterText(
          find.byKey(const ValueKey('filter-upper')),
          bounds.$2,
        );
        await tester.tap(find.text('选择日期范围'));
        await tester.pumpAndSettle();
        expect(find.byType(DateRangePickerDialog), findsOneWidget);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('filter-lower')))
              .controller!
              .text,
          bounds.$1,
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('filter-upper')))
              .controller!
              .text,
          bounds.$2,
        );
        expect(changes, isEmpty);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'calendar fits a narrow window and clears old validation errors',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mountHeader(
        tester,
        column: TaskColumn.finish,
        onFilterChanged: (_) {},
      );
      await openFilter(tester);
      await tester.enterText(
        find.byKey(const ValueKey('filter-lower')),
        '2026-03-04',
      );
      await tester.enterText(
        find.byKey(const ValueKey('filter-upper')),
        '2026-03-02',
      );
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.text('范围起始日期不能晚于结束日期。'), findsOneWidget);
      await tester.tap(find.text('选择日期范围'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(DateRangePickerDialog)).width,
        lessThanOrEqualTo(390),
      );
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('范围起始日期不能晚于结束日期。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('progress bounds stay between zero and one hundred', (
    tester,
  ) async {
    ColumnFilter? selected;
    await mountHeader(
      tester,
      column: TaskColumn.progress,
      width: 120,
      onFilterChanged: (value) => selected = value,
    );
    await openFilter(tester);
    await tester.tap(find.text('范围'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('filter-lower')), '-1');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('完成百分比必须在 0 到 100 之间。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('filter-lower')), '0');
    await tester.enterText(find.byKey(const ValueKey('filter-upper')), '101');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('完成百分比必须在 0 到 100 之间。'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('filter-upper')), '100');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(selected?.upper, '100');
    expect(tester.takeException(), isNull);
  });

  testWidgets('mode choices and duration display-value filtering', (
    tester,
  ) async {
    ColumnFilter? selected;
    await mountHeader(
      tester,
      column: TaskColumn.mode,
      width: 64,
      onFilterChanged: (value) => selected = value,
    );
    await openFilter(tester);
    for (final label in ['普通任务', '里程碑', '汇总任务']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('汇总任务'));
    await tester.pump();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(
      selected,
      const ColumnFilter(operator: ColumnFilterOperator.equals, text: '汇总任务'),
    );
    await mountHeader(
      tester,
      column: TaskColumn.duration,
      width: 66,
      onFilterChanged: (value) => selected = value,
    );
    await openFilter(tester);
    expect(find.text('范围'), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('filter-text')), '2 周');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(selected, const ColumnFilter(text: '2 周'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('predecessors accept specified ID or empty/nonempty', (
    tester,
  ) async {
    final changes = <ColumnFilter?>[];
    await mountHeader(
      tester,
      column: TaskColumn.predecessor,
      width: 90,
      onFilterChanged: changes.add,
    );
    await openFilter(tester);
    expect(find.text('等于'), findsNothing);
    expect(find.text('范围'), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('filter-text')), '12');
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(changes.last, const ColumnFilter(text: '12'));
    await openFilter(tester);
    await tester.tap(find.text('非空'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(
      changes.last,
      const ColumnFilter(operator: ColumnFilterOperator.notEmpty),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('8px resize target clamps widths and never opens filtering', (
    tester,
  ) async {
    final widths = <double?>[];
    await mountHeader(
      tester,
      onWidthChanged: widths.add,
      onFilterChanged: (_) => fail('Resize must not apply a filter'),
    );
    final target = find.byKey(const ValueKey('resize-name'));
    expect(tester.getSize(target).width, 8);
    await tester.drag(target, const Offset(-1000, 0));
    await tester.pumpAndSettle();
    expect(widths.last, TaskColumn.name.minWidth);
    expect(find.byType(TextField), findsNothing);
    await tester.drag(target, const Offset(2000, 0));
    await tester.pumpAndSettle();
    expect(widths.last, 1200);
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(widths.last, isNull);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('调整任务名称列宽'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resource header preserves its callback and a single label', (
    tester,
  ) async {
    String? resource;
    final longName = List.filled(100, '资源名称').join();
    await mountHeader(
      tester,
      column: TaskColumn.resource,
      width: 140,
      resources: [longName],
      onResourceFilterChanged: (value) => resource = value,
      onFilterChanged: (_) => fail('Legacy resource callback takes priority'),
    );
    expect(find.byType(ResourceFilterHeader), findsOneWidget);
    expect(find.text('资源名称'), findsOneWidget);
    await tester.tap(find.byType(ResourceFilterHeader));
    await tester.pumpAndSettle();
    await tester.tap(find.text(longName));
    await tester.pumpAndSettle();
    expect(resource, longName);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed popup handles long draft on narrow screen with keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await mountHeader(
      tester,
      alignment: Alignment.bottomRight,
      column: TaskColumn.notes,
      width: 90,
      onFilterChanged: (_) {},
    );
    await openFilter(tester);
    final popupScroll = find.byType(SingleChildScrollView);
    final before = tester.getSize(popupScroll);
    await tester.enterText(
      find.byKey(const ValueKey('filter-text')),
      List.filled(1000, '很长的备注').join(),
    );
    await tester.pump();
    expect(tester.getSize(popupScroll), before);
    expect(tester.getRect(popupScroll).right, lessThanOrEqualTo(382));
    expect(tester.getRect(popupScroll).bottom, lessThanOrEqualTo(544));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });
}
