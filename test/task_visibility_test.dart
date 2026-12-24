import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/design_system.dart';

ProjectTask task(
  int id, {
  String? name,
  int level = 1,
  bool summary = false,
  bool milestone = false,
  bool critical = false,
  int progress = 0,
  String resource = '',
  int day = 1,
}) => ProjectTask(
  id: id,
  name: name ?? 'Task $id',
  start: DateTime(2026, 1, day),
  finish: DateTime(2026, 2, 1),
  level: level,
  summary: summary,
  milestone: milestone,
  critical: critical,
  progress: progress,
  resource: resource,
);

// Straightforward reference for matching and grouped collapse semantics.
List<ProjectTask> reference(
  Project project, {
  String query = '',
  TaskFilter filter = TaskFilter.all,
  String? resourceFilter,
  bool grouped = true,
  bool ascending = true,
  bool milestones = true,
  Set<int> collapsed = const <int>{},
}) {
  bool matches(ProjectTask task) {
    if (!milestones && task.milestone) return false;
    if (resourceFilter != null) {
      final resources = task.resourceNames;
      if (resourceFilter.isEmpty
          ? resources.isNotEmpty
          : !resources.contains(resourceFilter)) {
        return false;
      }
    }
    if (!'${task.name} ${task.resource} ${task.id}'.toLowerCase().contains(
      query.trim().toLowerCase(),
    )) {
      return false;
    }
    return switch (filter) {
      TaskFilter.all => true,
      TaskFilter.active => task.progress > 0 && task.progress < 100,
      TaskFilter.done => task.progress == 100,
      TaskFilter.pending => task.progress == 0,
      TaskFilter.critical => task.critical,
      TaskFilter.milestones => task.milestone,
    };
  }

  final tasks = project.tasks;
  final result = <ProjectTask>[];
  int? collapsedLevel;
  for (var i = 0; i < tasks.length; i++) {
    final task = tasks[i];
    if (collapsedLevel != null && task.level <= collapsedLevel) {
      collapsedLevel = null;
    }
    if (collapsedLevel != null && grouped) {
      continue;
    }
    if (task.summary) {
      if (!grouped) continue;
      final children = <ProjectTask>[];
      for (
        var j = i + 1;
        j < tasks.length && tasks[j].level > task.level;
        j++
      ) {
        children.add(tasks[j]);
      }
      if (matches(task) || children.any(matches)) result.add(task);
      if (collapsed.contains(task.id)) collapsedLevel = task.level;
    } else if (matches(task)) {
      result.add(task);
    }
  }
  if (!grouped) {
    result.sort(
      (a, b) =>
          ascending ? a.start.compareTo(b.start) : b.start.compareTo(a.start),
    );
  }
  return result;
}

class CountingTask extends ProjectTask {
  CountingTask()
    : super(
        id: 1,
        name: 'Mixed CASE',
        start: DateTime(2026, 1, 1),
        finish: DateTime(2026, 2, 1),
        resource: ' Alice 、Bob、Alice、、 ',
      );

  int resourceReads = 0;

  @override
  List<String> get resourceNames {
    resourceReads++;
    return super.resourceNames;
  }
}

void main() {
  test('linear visibility matches original for irregular hierarchies', () {
    final random = Random(20261204);
    for (var sample = 0; sample < 12; sample++) {
      final project = Project(
        name: 'sample $sample',
        tasks: List.generate(
          35,
          (i) => task(
            i + 1,
            name: i % 4 == 0 ? 'Needle $i' : 'Other $i',
            level: random.nextInt(6),
            summary: random.nextBool(),
            milestone: random.nextBool(),
            critical: random.nextBool(),
            progress: [0, 30, 100][random.nextInt(3)],
            resource: ['', 'Alice', ' Alice 、Bob、Alice ', 'Alicex'][i % 4],
            day: random.nextInt(20) + 1,
          ),
        ),
      );
      final cache = TaskVisibilityCache(project);
      for (final filter in TaskFilter.values) {
        for (final query in ['', ' ', ' nEeDlE ', 'BOB', '17', 'absent']) {
          for (final resource in [null, '', 'Alice', 'Alicex']) {
            for (final grouped in [false, true]) {
              for (final milestones in [false, true]) {
                final ascending = random.nextBool();
                final collapsed = Set<int>.unmodifiable(
                  project.tasks
                      .where((task) => task.summary && task.id.isOdd)
                      .map((task) => task.id),
                );
                final actual = cache.visibleTasks(
                  query: query,
                  filter: filter,
                  resourceFilter: resource,
                  grouped: grouped,
                  ascending: ascending,
                  milestones: milestones,
                  collapsed: collapsed,
                );
                final expected = reference(
                  project,
                  query: query,
                  filter: filter,
                  resourceFilter: resource,
                  grouped: grouped,
                  ascending: ascending,
                  milestones: milestones,
                  collapsed: collapsed,
                );
                expect(actual, orderedEquals(expected));
              }
            }
          }
        }
      }
    }
  });

  test('filtered collapse respects nested phases and matching ancestors', () {
    final cache = TaskVisibilityCache(
      Project(
        name: 'nested',
        tasks: [
          task(1, name: 'Parent', summary: true),
          task(2, name: 'Nested', level: 2, summary: true),
          task(3, name: 'target', level: 3, resource: 'Alice', critical: true),
          task(4, name: 'target', level: 2, resource: 'Alice', critical: true),
          task(5, name: 'Other phase', summary: true),
          task(6, name: 'other', level: 2, resource: 'Bob'),
        ],
      ),
    );
    List<int> ids({Set<int> collapsed = const {}, bool grouped = true}) => cache
        .visibleTasks(
          query: 'target',
          filter: TaskFilter.critical,
          resourceFilter: 'Alice',
          collapsed: collapsed,
          grouped: grouped,
        )
        .map((task) => task.id)
        .toList();
    expect(ids(), [1, 2, 3, 4]);
    expect(ids(collapsed: Set<int>.unmodifiable({2})), [1, 2, 4]);
    expect(ids(collapsed: Set<int>.unmodifiable({1, 2})), [1]);
    expect(ids(collapsed: Set<int>.unmodifiable({1, 2}), grouped: false), [
      3,
      4,
    ]);
    expect(ids(), [1, 2, 3, 4]);
  });

  test('deep summary ancestry includes all matching descendants', () {
    const depth = 20000;
    final project = Project(
      name: 'deep',
      tasks: [
        for (var i = 0; i < depth; i++) task(i, level: i, summary: true),
        task(depth, name: 'target', level: depth),
        task(depth + 1, level: 0),
      ],
    );
    final cache = TaskVisibilityCache(project);
    final visible = cache.visibleTasks(query: 'target');
    expect(visible.length, depth + 1);
    expect(visible.last.id, depth);
    expect(cache.visibleTasks(query: 'absent'), isEmpty);
  });

  test(
    'summary self, non-summary boundary and whitespace collapse semantics',
    () {
      final cache = TaskVisibilityCache(
        Project(
          name: 'boundaries',
          tasks: [
            task(1, name: 'target', summary: true),
            task(2, level: 4),
            task(3, summary: true),
            task(4, level: 1), // Equal-level non-summary ends summary 3.
            task(5, name: 'target', level: 5, summary: true),
            task(6, level: 7, milestone: true),
          ],
        ),
      );
      List<int> ids(List<ProjectTask> tasks) =>
          tasks.map((task) => task.id).toList();
      expect(ids(cache.visibleTasks(query: 'target')), [1, 5]);
      final collapsed = Set<int>.unmodifiable({1});
      expect(ids(cache.visibleTasks(collapsed: collapsed)), [1, 3, 4, 5, 6]);
      expect(ids(cache.visibleTasks(query: ' ', collapsed: collapsed)), [
        1,
        3,
        4,
        5,
        6,
      ]);
      expect(ids(cache.visibleTasks(milestones: false, collapsed: collapsed)), [
        1,
        3,
        4,
        5,
      ]);
      expect(ids(cache.visibleTasks(grouped: false)), [2, 4, 6]);
    },
  );

  test('preprocessing persists across exact cache keys and filter changes', () {
    final counted = CountingTask();
    final cache = TaskVisibilityCache(Project(name: 'cache', tasks: [counted]));
    expect(cache.resourceOptions, ['Alice', 'Bob']);
    final initial = cache.visibleTasks();
    expect(identical(cache.visibleTasks(), initial), isTrue);
    final searched = cache.visibleTasks(query: ' mixed case ');
    expect(searched, [counted]);
    expect(
      identical(cache.visibleTasks(query: ' mixed case '), searched),
      isTrue,
    );
    expect(identical(searched, initial), isFalse);
    final filtered = cache.visibleTasks(resourceFilter: 'Alice');
    expect(filtered, [counted]);
    expect(
      identical(cache.visibleTasks(resourceFilter: 'Alice'), filtered),
      isTrue,
    );
    expect(cache.visibleTasks(resourceFilter: 'Ali'), isEmpty);
    expect(cache.visibleTasks(resourceFilter: ''), isEmpty);
    expect(cache.visibleTasks(filter: TaskFilter.done), isEmpty);
    expect(cache.resourceOptions, ['Alice', 'Bob']);
    expect(counted.resourceReads, 1);
    expect(() => initial.clear(), throwsUnsupportedError);
  });

  test('each visibility-affecting state invalidates the last result', () {
    final cache = TaskVisibilityCache(
      Project(
        name: 'state',
        tasks: [task(1, summary: true), task(2, level: 2, milestone: true)],
      ),
    );
    var previous = cache.visibleTasks();
    void changed(List<ProjectTask> next) {
      expect(identical(next, previous), isFalse);
      previous = next;
    }

    changed(cache.visibleTasks(query: 'Task'));
    changed(cache.visibleTasks(filter: TaskFilter.pending));
    changed(cache.visibleTasks(resourceFilter: ''));
    changed(cache.visibleTasks(grouped: false));
    changed(cache.visibleTasks(ascending: false));
    changed(cache.visibleTasks(milestones: false));
    final collapsed = Set<int>.unmodifiable({1});
    changed(cache.visibleTasks(collapsed: collapsed));
    expect(
      identical(cache.visibleTasks(collapsed: collapsed), previous),
      isTrue,
    );
  });

  testWidgets(
    'workspace reuses visibility on selection zoom theme and view changes',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1018);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final project = Project(
        name: 'first',
        tasks: [
          task(1, summary: true),
          task(2, level: 2, resource: 'Alice'),
        ],
      );
      Future<void> mount(Project project, {bool dark = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: lensTheme(),
            darkTheme: lensTheme(brightness: Brightness.dark),
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            home: WorkspaceScreen(
              project: project,
              onHome: () {},
              onPick: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      GanttView gantt() => tester.widget<GanttView>(find.byType(GanttView));
      await mount(project);
      await tester.tap(find.text('甘特图'));
      await tester.pumpAndSettle();
      final initial = gantt().tasks;
      gantt().onSelect(project.tasks.last);
      await tester.pumpAndSettle();
      expect(identical(gantt().tasks, initial), isTrue);
      await tester.tap(find.byTooltip('关闭任务详情'));
      await tester.pumpAndSettle();
      expect(identical(gantt().tasks, initial), isTrue);
      await tester.tap(find.byTooltip('放大时间轴'));
      await tester.pumpAndSettle();
      expect(identical(gantt().tasks, initial), isTrue);
      await mount(project, dark: true);
      expect(identical(gantt().tasks, initial), isTrue);
      gantt().onResourceFilterChanged!(null);
      await tester.pumpAndSettle();
      expect(identical(gantt().tasks, initial), isTrue);
      await tester.tap(find.text('任务表'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('甘特图'));
      await tester.pumpAndSettle();
      expect(identical(gantt().tasks, initial), isTrue);

      await tester.tap(find.byTooltip('折叠所有阶段'));
      await tester.pumpAndSettle();
      expect(gantt().tasks.map((task) => task.id), [1]);
      gantt().onResourceFilterChanged!('Alice');
      await tester.pumpAndSettle();
      expect(gantt().tasks.map((task) => task.id), [1]);
      gantt().onToggle(project.tasks.first);
      await tester.pumpAndSettle();
      expect(gantt().tasks.map((task) => task.id), [1, 2]);
      gantt().onSelect(project.tasks.last);
      await tester.pumpAndSettle();

      await mount(
        Project(
          name: 'second',
          tasks: [
            task(1, summary: true),
            task(3, level: 2, resource: 'Bob'),
          ],
        ),
        dark: true,
      );
      expect(gantt().tasks.map((task) => task.id), [1, 3]);
      expect(gantt().resourceOptions, ['Bob']);
      expect(gantt().resourceFilter, isNull);
      expect(gantt().collapsed, isEmpty);
      expect(gantt().selectedId, isNull);
      expect(find.text('任务详情'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
