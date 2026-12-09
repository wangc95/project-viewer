import 'dart:math' as math;
import 'dart:ui';

import 'project.dart';

/// Immutable chart-local geometry. Neither scrolling nor table widths change it.
class GanttDependencyGeometry {
  GanttDependencyGeometry({
    required this.sourceId,
    required this.targetId,
    required this.critical,
    required List<Offset> points,
    required List<Offset> arrow,
  }) : points = List.unmodifiable(points),
       arrow = List.unmodifiable(arrow),
       path = _path(points),
       arrowPath = _path(arrow),
       bounds = _bounds([...points, ...arrow]);

  final int sourceId, targetId;
  final bool critical;
  final List<Offset> points, arrow;
  final Path path, arrowPath;
  final Rect bounds;

  static Path _path(List<Offset> points) {
    final result = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      result.lineTo(point.dx, point.dy);
    }
    return result;
  }

  static Rect _bounds(List<Offset> points) {
    var left = points.first.dx, right = left;
    var top = points.first.dy, bottom = top;
    for (final point in points.skip(1)) {
      left = math.min(left, point.dx);
      right = math.max(right, point.dx);
      top = math.min(top, point.dy);
      bottom = math.max(bottom, point.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  /// Test the routed segments, not just the endpoints (or bounding box).
  bool intersects(Rect viewport) {
    final clip = viewport.inflate(1);
    if (!bounds.inflate(1).overlaps(clip)) return false;
    bool intersectsSegments(List<Offset> vertices) {
      for (var i = 1; i < vertices.length; i++) {
        if (Rect.fromPoints(
          vertices[i - 1],
          vertices[i],
        ).inflate(1).overlaps(clip)) {
          return true;
        }
      }
      return false;
    }

    return intersectsSegments(points) || intersectsSegments(arrow);
  }
}

/// A centered vertical interval tree over precomputed routed dependencies.
/// Query cost depends on intersecting routes, rather than total task count.
class GanttDependencyIndex {
  GanttDependencyIndex._(this.edges, this._root);

  factory GanttDependencyIndex({
    required List<ProjectTask> tasks,
    required DateTime start,
    required double weekWidth,
    bool demo = false,
    double rowHeight = 34,
  }) {
    final rows = {for (var i = 0; i < tasks.length; i++) tasks[i].id: i};
    final uidRows = {for (var i = 0; i < tasks.length; i++) ?tasks[i].uid: i};
    final edges = <GanttDependencyGeometry>[];
    double x(ProjectTask task, bool finish) =>
        (finish
            ? task.finish.difference(start).inDays +
                  (task.milestone ? 0 : (demo ? 3 : 1))
            : task.start.difference(start).inDays) /
        7 *
        weekWidth;
    for (var i = 0; i < tasks.length; i++) {
      final task = tasks[i];
      for (final link in task.links) {
        final uid = link.uid;
        final previous = uid == null ? rows[link.id] : uidRows[uid];
        if (previous == null || previous == i) continue;
        final source = tasks[previous];
        final fromStart =
            link.type == 'START_START' || link.type == 'START_FINISH';
        final toFinish =
            link.type == 'FINISH_FINISH' || link.type == 'START_FINISH';
        final x1 = x(source, !fromStart), x2 = x(task, toFinish);
        final y1 = (previous + .5) * rowHeight;
        final y2 = (i + .5) * rowHeight;
        final points = <Offset>[Offset(x1, y1)];
        if (x2 > x1 + 10) {
          points.addAll([
            Offset(x1 + 6, y1),
            Offset(x1 + 6, y2),
            Offset(x2 - 2, y2),
          ]);
        } else {
          final bend = math.max(2.0, x2 - 7);
          points.addAll([
            Offset(x1 + 5, y1),
            Offset(x1 + 5, y1 + 15),
            Offset(bend, y1 + 15),
            Offset(bend, y2),
            Offset(x2 - 2, y2),
          ]);
        }
        edges.add(
          GanttDependencyGeometry(
            sourceId: source.id,
            targetId: task.id,
            critical: task.critical,
            points: points,
            arrow: [
              Offset(x2 - 5, y2 - 3),
              Offset(x2 - 2, y2),
              Offset(x2 - 5, y2 + 3),
            ],
          ),
        );
      }
    }
    final sorted = [...edges]
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));
    return GanttDependencyIndex._(
      List.unmodifiable(edges),
      _VerticalIntervals.build(sorted),
    );
  }

  final List<GanttDependencyGeometry> edges;
  final _VerticalIntervals? _root;

  Iterable<GanttDependencyGeometry> query(Rect viewport) sync* {
    if (viewport.isEmpty || _root == null) return;
    for (final edge in _root.query(viewport.top - 2, viewport.bottom + 2)) {
      if (edge.intersects(viewport)) yield edge;
    }
  }
}

class _VerticalIntervals {
  _VerticalIntervals(
    this.center,
    this.byTop,
    this.byBottom,
    this.left,
    this.right,
  );

  final double center;
  final List<GanttDependencyGeometry> byTop, byBottom;
  final _VerticalIntervals? left, right;

  static _VerticalIntervals? build(List<GanttDependencyGeometry> sorted) {
    if (sorted.isEmpty) return null;
    final center = sorted[sorted.length ~/ 2].bounds.center.dy;
    final left = <GanttDependencyGeometry>[];
    final right = <GanttDependencyGeometry>[];
    final crossing = <GanttDependencyGeometry>[];
    for (final edge in sorted) {
      if (edge.bounds.bottom < center) {
        left.add(edge);
      } else if (edge.bounds.top > center) {
        right.add(edge);
      } else {
        crossing.add(edge);
      }
    }
    return _VerticalIntervals(
      center,
      [...crossing]..sort((a, b) => a.bounds.top.compareTo(b.bounds.top)),
      crossing..sort((a, b) => b.bounds.bottom.compareTo(a.bounds.bottom)),
      build(left),
      build(right),
    );
  }

  Iterable<GanttDependencyGeometry> query(double top, double bottom) sync* {
    if (bottom < center) {
      for (final edge in byTop) {
        if (edge.bounds.top > bottom) break;
        yield edge;
      }
      if (left != null) yield* left!.query(top, bottom);
    } else if (top > center) {
      for (final edge in byBottom) {
        if (edge.bounds.bottom < top) break;
        yield edge;
      }
      if (right != null) yield* right!.query(top, bottom);
    } else {
      yield* byTop;
      if (left != null) yield* left!.query(top, bottom);
      if (right != null) yield* right!.query(top, bottom);
    }
  }
}

/// Identity cache deliberately excludes selection, theme and column widths.
class GanttDependencyCache {
  List<ProjectTask>? _tasks;
  DateTime? _start;
  double? _weekWidth;
  bool? _demo;
  GanttDependencyIndex? _index;
  int _buildCount = 0;

  int get buildCount => _buildCount;

  GanttDependencyIndex resolve({
    required List<ProjectTask> tasks,
    required DateTime start,
    required double weekWidth,
    bool demo = false,
  }) {
    if (_index == null ||
        !identical(tasks, _tasks) ||
        start != _start ||
        weekWidth != _weekWidth ||
        demo != _demo) {
      _tasks = tasks;
      _start = start;
      _weekWidth = weekWidth;
      _demo = demo;
      _index = GanttDependencyIndex(
        tasks: tasks,
        start: start,
        weekWidth: weekWidth,
        demo: demo,
      );
      _buildCount++;
    }
    return _index!;
  }
}
