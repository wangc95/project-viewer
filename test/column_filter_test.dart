import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/models/task_column.dart';
import 'package:project_viewer/screens/workspace_screen.dart';

void main() {
  final task = ProjectTask(
    id: 12,
    name: '接口 Alpha 验收',
    start: DateTime(2026, 1, 2),
    finish: DateTime(2026, 2, 3),
    progress: 45,
    resource: 'Alice、Bob',
    durationDays: 3,
    predecessor: '2, 23',
    notes: '需要 Review',
  );
  test('numeric equality and predecessor ranges agree with cache', () {
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: '012',
      ).matches(TaskColumn.id, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: '45.0',
      ).matches(TaskColumn.progress, task),
      isTrue,
    );
    final cache = TaskVisibilityCache(Project(name: 'range', tasks: [task]));
    const condition = ColumnFilter(
      operator: ColumnFilterOperator.range,
      text: '2',
      lower: '100',
      upper: '200',
    );
    expect(condition.matches(TaskColumn.predecessor, task), isFalse);
    expect(
      cache.visibleTasks(
        columnFilters: const {TaskColumn.predecessor: condition},
      ),
      isEmpty,
    );
    expect(cache.progress, 45);
    expect(cache.start, task.start);
  });

  test('all column values and matching respect type semantics', () {
    expect(TaskColumn.values.map((column) => column.value(task)).length, 10);
    expect(
      const ColumnFilter(text: 'alpha').matches(TaskColumn.name, task),
      isTrue,
    );
    expect(
      const ColumnFilter(text: 'review').matches(TaskColumn.notes, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: '3 天',
      ).matches(TaskColumn.duration, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: '3 周',
      ).matches(TaskColumn.duration, task),
      isFalse,
    );
    expect(
      const ColumnFilter(text: '2').matches(TaskColumn.predecessor, task),
      isTrue,
    );
    expect(
      const ColumnFilter(text: '3').matches(TaskColumn.predecessor, task),
      isFalse,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: '普通任务',
      ).matches(TaskColumn.mode, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: 'Alice',
      ).matches(TaskColumn.resource, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.equals,
        text: 'Ali',
      ).matches(TaskColumn.resource, task),
      isFalse,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.range,
        lower: '12',
        upper: '12',
      ).matches(TaskColumn.id, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.range,
        lower: '46',
      ).matches(TaskColumn.progress, task),
      isFalse,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.range,
        lower: '2026-01-02',
        upper: '2026-01-02',
      ).matches(TaskColumn.start, task),
      isTrue,
    );
    expect(
      const ColumnFilter(
        operator: ColumnFilterOperator.range,
        upper: '2026-02-02',
      ).matches(TaskColumn.finish, task),
      isFalse,
    );
    expect(parseColumnDate('2026-02-30'), isNull);
    expect(parseColumnDate('2026-2-3'), isNull);
  });
  test('empty conditions and cache agree with standalone matching', () {
    final empty = ProjectTask(
      id: 3,
      name: 'Empty',
      start: task.start,
      finish: task.finish,
    );
    final cache = TaskVisibilityCache(
      Project(name: 'matching', tasks: [task, empty]),
    );
    for (final column in TaskColumn.values) {
      for (final condition in [
        const ColumnFilter(text: 'a'),
        const ColumnFilter(operator: ColumnFilterOperator.empty),
        const ColumnFilter(operator: ColumnFilterOperator.notEmpty),
        ColumnFilter(
          operator: ColumnFilterOperator.equals,
          text: column.value(task),
        ),
      ]) {
        final filters = Map<TaskColumn, ColumnFilter>.unmodifiable({
          column: condition,
        });
        expect(
          cache.visibleTasks(grouped: false, columnFilters: filters),
          [
            task,
            empty,
          ].where((task) => condition.matches(column, task)).toList(),
        );
      }
    }
  });
  test('multiple column conditions preserve ancestors and collapsed state', () {
    final parent = ProjectTask(
      id: 1,
      name: 'Parent',
      start: task.start,
      finish: task.finish,
      summary: true,
    );
    final leaf = ProjectTask(
      id: 12,
      name: task.name,
      start: task.start,
      finish: task.finish,
      level: 2,
      progress: 45,
      resource: task.resource,
      notes: task.notes,
    );
    final cache = TaskVisibilityCache(
      Project(name: 'nested', tasks: [parent, leaf]),
    );
    final filters = Map<TaskColumn, ColumnFilter>.unmodifiable({
      TaskColumn.name: const ColumnFilter(text: 'alpha'),
      TaskColumn.progress: const ColumnFilter(
        operator: ColumnFilterOperator.range,
        lower: '40',
        upper: '50',
      ),
    });
    final visible = cache.visibleTasks(columnFilters: filters);
    expect(visible, [parent, leaf]);
    expect(
      identical(cache.visibleTasks(columnFilters: filters), visible),
      isTrue,
    );
    expect(
      cache.visibleTasks(
        columnFilters: filters,
        collapsed: Set<int>.unmodifiable({1}),
      ),
      [parent],
    );
    expect(
      cache.visibleTasks(
        columnFilters: Map.unmodifiable({
          ...filters,
          TaskColumn.notes: const ColumnFilter(text: 'missing'),
        }),
      ),
      isEmpty,
    );
  });
}
