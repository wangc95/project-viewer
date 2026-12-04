import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/gantt_dependencies.dart';
import 'package:project_viewer/models/project.dart';

void main() {
  final start = DateTime(2026, 1, 1);
  ProjectTask task(
    int id, {
    int day = 0,
    int duration = 7,
    bool milestone = false,
    bool summary = false,
    List<TaskDependency> links = const [],
  }) => ProjectTask(
    id: id,
    name: 'Task $id',
    start: start.add(Duration(days: day)),
    finish: start.add(Duration(days: day + duration)),
    milestone: milestone,
    summary: summary,
    dependencies: links,
  );

  test('four dependency types anchor to the correct task dates', () {
    final tasks = [
      task(1),
      for (final type in [
        'FINISH_START',
        'START_START',
        'FINISH_FINISH',
        'START_FINISH',
      ])
        task(
          2 +
              [
                'FINISH_START',
                'START_START',
                'FINISH_FINISH',
                'START_FINISH',
              ].indexOf(type),
          day: 21,
          links: [TaskDependency(id: 1, type: type)],
        ),
    ];
    final index = GanttDependencyIndex(
      tasks: tasks,
      start: start,
      weekWidth: 70,
    );
    expect(index.edges.length, 4);
    final fs = index.edges[0], ss = index.edges[1];
    final ff = index.edges[2], sf = index.edges[3];
    expect(fs.points.first, const Offset(80, 17));
    expect(ss.points.first, const Offset(0, 17));
    expect(ff.points.first.dx, 80);
    expect(sf.points.first.dx, 0);
    expect(fs.points.last.dx, 208);
    expect(ss.points.last.dx, 208);
    expect(ff.points.last.dx, 288);
    expect(sf.points.last.dx, 288);
    expect(fs.arrow[1], fs.points.last);
  });

  test(
    'milestones have no finish padding while demo bars retain three days',
    () {
      final milestones = [
        task(1, duration: 0, milestone: true),
        task(
          2,
          day: 14,
          duration: 0,
          milestone: true,
          links: const [TaskDependency(id: 1, type: 'FINISH_FINISH')],
        ),
      ];
      final index = GanttDependencyIndex(
        tasks: milestones,
        start: start,
        weekWidth: 70,
        demo: true,
      );
      expect(index.edges.single.points.first.dx, 0);
      expect(index.edges.single.points.last.dx, 138);
      final demo = GanttDependencyIndex(
        tasks: [
          task(1),
          task(2, day: 21, links: const [TaskDependency(id: 1)]),
        ],
        start: start,
        weekWidth: 70,
        demo: true,
      );
      expect(demo.edges.single.points.first.dx, 100);
    },
  );

  test(
    'unknown and summary endpoints are omitted, predecessors still work',
    () {
      final predecessor = ProjectTask(
        id: 3,
        name: 'Fallback predecessor',
        start: start,
        finish: start,
        predecessor: '1, 999',
      );
      final index = GanttDependencyIndex(
        tasks: [
          task(1),
          task(2, summary: true),
          predecessor,
          task(4, links: const [TaskDependency(id: 2)]),
          task(5, summary: true, links: const [TaskDependency(id: 1)]),
        ],
        start: start,
        weekWidth: 70,
      );
      expect(index.edges.length, 1);
      expect(index.edges.single.sourceId, 1);
      expect(index.edges.single.targetId, 3);
      expect(
        GanttDependencyIndex(
          tasks: [],
          start: start,
          weekWidth: 70,
        ).query(const Rect.fromLTWH(0, 0, 100, 100)),
        isEmpty,
      );
    },
  );

  test(
    'route crossing the viewport survives with both endpoints offscreen',
    () {
      final tasks = [
        task(1),
        for (var id = 2; id < 100; id++) task(id),
        task(100, day: 21, links: const [TaskDependency(id: 1)]),
      ];
      final index = GanttDependencyIndex(
        tasks: tasks,
        start: start,
        weekWidth: 70,
      );
      final viewport = const Rect.fromLTWH(80, 1000, 20, 200);
      final edge = index.edges.single;
      expect(viewport.contains(edge.points.first), isFalse);
      expect(viewport.contains(edge.points.last), isFalse);
      expect(index.query(viewport), [edge]);
      // The large edge bounding box overlaps this rect, but its routed path does not.
      expect(index.query(const Rect.fromLTWH(140, 1000, 20, 200)), isEmpty);
    },
  );

  test(
    '10k interval queries match a full geometry scan and stay selective',
    () {
      final tasks = List.generate(
        10000,
        (i) => task(
          i + 1,
          day: (i % 30) * 7,
          links: i == 0
              ? const []
              : [
                  TaskDependency(id: i),
                  if (i % 500 == 0) const TaskDependency(id: 1),
                ],
        ),
      );
      final index = GanttDependencyIndex(
        tasks: tasks,
        start: start,
        weekWidth: 40,
      );
      for (final y in [0.0, 10000.0, 150000.0, 339000.0]) {
        final viewport = Rect.fromLTWH(0, y, 1400, 500);
        final queried = index.query(viewport).toSet();
        expect(
          queried,
          index.edges.where((edge) => edge.intersects(viewport)).toSet(),
        );
        expect(queried.length, lessThan(60));
      }
    },
  );

  test('identity cache rebuilds only for tasks, start, zoom and demo', () {
    final cache = GanttDependencyCache();
    final tasks = [
      task(1),
      task(2, links: const [TaskDependency(id: 1)]),
    ];
    final first = cache.resolve(tasks: tasks, start: start, weekWidth: 40);
    expect(
      identical(
        first,
        cache.resolve(tasks: tasks, start: start, weekWidth: 40),
      ),
      isTrue,
    );
    expect(cache.buildCount, 1);
    cache.resolve(tasks: [...tasks], start: start, weekWidth: 40);
    expect(cache.buildCount, 2);
    cache.resolve(tasks: tasks, start: start, weekWidth: 80);
    expect(cache.buildCount, 3);
    cache.resolve(tasks: tasks, start: start, weekWidth: 80, demo: true);
    expect(cache.buildCount, 4);
    cache.resolve(
      tasks: tasks,
      start: start.add(const Duration(days: 1)),
      weekWidth: 80,
      demo: true,
    );
    expect(cache.buildCount, 5);
  });
}
