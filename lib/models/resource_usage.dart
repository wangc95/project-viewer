import 'project.dart';

enum ResourceScale { day, week, month }

class ResourceBucket {
  const ResourceBucket({
    required this.start,
    required this.finish,
    required this.label,
    required this.groupLabel,
  });

  final DateTime start;
  final DateTime finish;
  final String label;
  final String groupLabel;
}

class ResourceCell {
  const ResourceCell({
    required this.workHours,
    required this.knownWorkHours,
    required this.load,
    required this.capacityHours,
    required this.overloaded,
    required this.estimatedCapacity,
    required this.hasMissingPeriods,
  });

  /// Null means that this cell has incomplete or unavailable period coverage.
  final double? workHours;

  /// Known period data, even when [workHours] is null because it is partial.
  final double? knownWorkHours;
  final double? load;
  final double? capacityHours;
  final bool overloaded;
  final bool estimatedCapacity;
  final bool hasMissingPeriods;
}

class ResourceRow {
  ResourceRow({
    required this.resource,
    required Iterable<ProjectTask> tasks,
    required Iterable<ProjectAssignment> assignments,
    required this.workHours,
    required this.cost,
    required this.peakLoad,
    required this.overloaded,
    required this.estimatedCapacity,
    required this.workHoursPartial,
    required this.costPartial,
    required this.hasMissingPeriods,
    required this._minutesPerDay,
    required this._minutesPerWeek,
  }) : tasks = List.unmodifiable(tasks),
       assignments = List.unmodifiable(assignments);

  final ProjectResource resource;
  final List<ProjectTask> tasks;
  final List<ProjectAssignment> assignments;
  final double? workHours;
  final double? cost;
  final double? peakLoad;
  final bool overloaded;
  final bool estimatedCapacity;
  final bool workHoursPartial;
  final bool costPartial;
  final bool hasMissingPeriods;
  final int _minutesPerDay;
  final int _minutesPerWeek;

  List<ResourceCell> cells(List<ResourceBucket> buckets) => [
    for (final bucket in buckets) _cell(bucket),
  ];

  ResourceCell _cell(ResourceBucket bucket) {
    var known = 0.0;
    var hasKnown = false;
    var missing = false;
    var importedCapacity = 0.0;
    var hasImportedCapacity = false;
    var missingImportedCapacity = false;

    for (final assignment in assignments) {
      final periods = assignment.periods;
      final activeStart = assignment.start ?? _periodStart(periods);
      final activeFinish = assignment.finish ?? _periodFinish(periods);
      final active = activeStart != null && activeFinish != null
          ? _overlaps(activeStart, activeFinish, bucket.start, bucket.finish)
          : true;
      if (!active) continue;
      if (periods.isEmpty) {
        if (assignment.workHours == 0) {
          hasKnown = true;
        } else {
          missing = true;
        }
        continue;
      }
      var overlappingPeriod = false;
      for (final period in periods) {
        final overlapStart = period.start.isAfter(bucket.start)
            ? period.start
            : bucket.start;
        final overlapFinish = period.finish.isBefore(bucket.finish)
            ? period.finish
            : bucket.finish;
        final totalMicros = period.finish
            .difference(period.start)
            .inMicroseconds;
        final overlapMicros = overlapFinish
            .difference(overlapStart)
            .inMicroseconds;
        if (totalMicros <= 0 || overlapMicros <= 0) continue;
        overlappingPeriod = true;
        final fraction = overlapMicros / totalMicros;
        known += period.workHours * fraction;
        hasKnown = true;
        if (period.capacityHours case final capacity?) {
          importedCapacity += capacity * fraction;
          hasImportedCapacity = true;
        } else {
          missingImportedCapacity = true;
        }
      }
      if (!overlappingPeriod && activeStart != null && activeFinish != null) {
        missing = true;
      }
    }

    final hasWorkCapacity = resource.type == null || resource.type == 'work';
    final capacity = !hasWorkCapacity
        ? null
        : hasImportedCapacity && !missingImportedCapacity
        ? importedCapacity
        : _estimatedCapacity(bucket);
    final estimated =
        hasWorkCapacity && !(hasImportedCapacity && !missingImportedCapacity);
    final load = capacity != null && capacity > 0 && hasKnown
        ? known / capacity * 100
        : null;
    return ResourceCell(
      workHours: hasKnown && !missing ? known : null,
      knownWorkHours: hasKnown ? known : null,
      load: load,
      capacityHours: capacity,
      overloaded: load != null && load > 100,
      estimatedCapacity: estimated,
      hasMissingPeriods: missing,
    );
  }

  double? _estimatedCapacity(ResourceBucket bucket) {
    if (resource.type != null && resource.type != 'work') return null;
    final units = resource.maxUnits;
    if (units == null || units <= 0) return null;
    var weekdays = 0;
    for (
      var date = bucket.start;
      date.isBefore(bucket.finish);
      date = date.add(const Duration(days: 1))
    ) {
      if (date.weekday <= DateTime.friday) weekdays++;
    }
    final minutesPerDay = _minutesPerWeek > 0
        ? _minutesPerWeek / 5
        : _minutesPerDay.toDouble();
    return weekdays * minutesPerDay / 60 * units / 100;
  }
}

class ResourceUsage {
  ResourceUsage(Project project) : _project = project {
    final resources = <int, ProjectResource>{
      for (final resource in project.resources) resource.uid: resource,
    };
    final assignmentsByResource = <int, List<ProjectAssignment>>{};
    for (final assignment in project.assignments) {
      assignmentsByResource
          .putIfAbsent(assignment.resourceUid, () => [])
          .add(assignment);
      resources.putIfAbsent(
        assignment.resourceUid,
        () => ProjectResource(
          uid: assignment.resourceUid,
          id: assignment.resourceUid,
          name: '资源 ${assignment.resourceUid}',
        ),
      );
    }
    final tasksByUid = <int, ProjectTask>{
      for (final task in project.tasks)
        if (task.uid != null) task.uid!: task,
    };
    final builtRows = <ResourceRow>[];
    for (final resource in resources.values) {
      final assignments =
          assignmentsByResource[resource.uid] ?? const <ProjectAssignment>[];
      final tasks = <ProjectTask>{};
      for (final assignment in assignments) {
        final task = tasksByUid[assignment.taskUid];
        if (task != null) tasks.add(task);
      }
      for (final task in project.tasks) {
        if (task.resourceUids.contains(resource.uid)) tasks.add(task);
      }
      final assignmentWork = assignments.map((a) => a.workHours).toList();
      final assignmentCost = assignments.map((a) => a.cost).toList();
      final knownWork = assignmentWork.whereType<double>().toList();
      final knownCost = assignmentCost.whereType<double>().toList();
      final rowWork =
          resource.workHours ??
          (knownWork.length == assignmentWork.length && knownWork.isNotEmpty
              ? _sum(knownWork)
              : null);
      final rowCost =
          resource.cost ??
          (knownCost.length == assignmentCost.length && knownCost.isNotEmpty
              ? _sum(knownCost)
              : null);
      final row = ResourceRow(
        resource: resource,
        tasks: tasks,
        assignments: assignments,
        workHours: rowWork,
        cost: rowCost,
        peakLoad: null,
        overloaded: false,
        estimatedCapacity: true,
        workHoursPartial:
            resource.workHours == null &&
            knownWork.isNotEmpty &&
            knownWork.length < assignmentWork.length,
        costPartial:
            resource.cost == null &&
            knownCost.isNotEmpty &&
            knownCost.length < assignmentCost.length,
        hasMissingPeriods: assignments.any(
          (a) => a.periods.isEmpty && a.workHours != 0,
        ),
        minutesPerDay: project.minutesPerDay,
        minutesPerWeek: project.minutesPerWeek,
      );
      final activeDays = <DateTime>{};
      for (final assignment in assignments) {
        for (final period in assignment.periods) {
          for (
            var day = _bucketStart(period.start, ResourceScale.day);
            day.isBefore(period.finish);
            day = DateTime(day.year, day.month, day.day + 1)
          ) {
            activeDays.add(day);
          }
        }
      }
      final loads = row
          .cells([
            for (final day in activeDays)
              ResourceBucket(
                start: day,
                finish: DateTime(day.year, day.month, day.day + 1),
                label: '',
                groupLabel: '',
              ),
          ])
          .map((cell) => cell.load)
          .whereType<double>();
      final peak = loads.isEmpty ? null : loads.reduce((a, b) => a > b ? a : b);
      builtRows.add(
        ResourceRow(
          resource: row.resource,
          tasks: row.tasks,
          assignments: row.assignments,
          workHours: row.workHours,
          cost: row.cost,
          peakLoad: peak,
          overloaded: peak != null && peak > 100,
          estimatedCapacity: true,
          workHoursPartial: row.workHoursPartial,
          costPartial: row.costPartial,
          hasMissingPeriods: row.hasMissingPeriods,
          minutesPerDay: project.minutesPerDay,
          minutesPerWeek: project.minutesPerWeek,
        ),
      );
    }

    final legacyNames = <String>{
      for (final task in project.tasks)
        for (final name in task.resourceNames)
          if (!project.resources.any((r) => r.name == name)) name,
    };
    final sortedNames = legacyNames.toList()..sort();
    for (var i = 0; i < sortedNames.length; i++) {
      final name = sortedNames[i];
      final uid = -(i + 1);
      builtRows.add(
        ResourceRow(
          resource: ProjectResource(uid: uid, id: uid, name: name),
          tasks: project.tasks.where(
            (task) => task.resourceNames.contains(name),
          ),
          assignments: const [],
          workHours: null,
          cost: null,
          peakLoad: null,
          overloaded: false,
          estimatedCapacity: true,
          workHoursPartial: false,
          costPartial: false,
          hasMissingPeriods: true,
          minutesPerDay: project.minutesPerDay,
          minutesPerWeek: project.minutesPerWeek,
        ),
      );
    }
    rows = List.unmodifiable(builtRows);
  }

  final Project _project;
  late final List<ResourceRow> rows;
  DateTime? get start => _bounds(_project).$1;
  DateTime? get finish => _bounds(_project).$2;
  double? get workHours => _nullableSum(rows.map((row) => row.workHours));
  double? get cost => _nullableSum(rows.map((row) => row.cost));
  double? get peakLoad {
    final values = rows.map((row) => row.peakLoad).whereType<double>().toList();
    return values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);
  }

  int get overloadedCount => rows.where((row) => row.overloaded).length;
  bool get estimatedCapacity => true;
  bool get workHoursPartial =>
      rows.any((row) => row.workHoursPartial) ||
      _hasMixedUnknown(rows.map((row) => row.workHours));
  bool get costPartial =>
      rows.any((row) => row.costPartial) ||
      _hasMixedUnknown(rows.map((row) => row.cost));

  List<ResourceBucket> buckets(
    ResourceScale scale, {
    int offset = 0,
    int limit = 400,
  }) {
    if (offset < 0 || limit <= 0) return const [];
    return _makeBuckets(
      _bounds(_project).$1,
      _bounds(_project).$2,
      scale,
      offset: offset,
      limit: limit.clamp(0, 400),
    );
  }
}

(DateTime?, DateTime?) _bounds(Project project) {
  final starts = <DateTime>[];
  final finishes = <DateTime>[];
  for (final assignment in project.assignments) {
    for (final period in assignment.periods) {
      starts.add(period.start);
      finishes.add(period.finish);
    }
    if (assignment.start != null) starts.add(assignment.start!);
    if (assignment.finish != null) finishes.add(assignment.finish!);
  }
  starts.addAll(project.tasks.map((task) => task.start));
  if (finishes.isEmpty) {
    finishes.addAll(
      project.tasks.map(
        (task) =>
            DateTime(task.finish.year, task.finish.month, task.finish.day + 1),
      ),
    );
  }
  return (_minDate(starts), _maxDate(finishes));
}

List<ResourceBucket> _makeBuckets(
  DateTime? first,
  DateTime? last,
  ResourceScale scale, {
  required int offset,
  required int limit,
}) {
  if (first == null || last == null) return const [];
  var cursor = _bucketStart(first, scale);
  final result = <ResourceBucket>[];
  var index = 0;
  while (cursor.isBefore(last)) {
    final next = _nextBucket(cursor, scale);
    if (index >= offset && result.length < limit) {
      result.add(
        ResourceBucket(
          start: cursor,
          finish: next,
          label: _bucketLabel(cursor, scale),
          groupLabel: scale == ResourceScale.month
              ? '${cursor.year}'
              : '${cursor.year}/${cursor.month.toString().padLeft(2, '0')}',
        ),
      );
    }
    if (result.length >= limit) break;
    cursor = next;
    index++;
  }
  return List.unmodifiable(result);
}

DateTime _bucketStart(DateTime date, ResourceScale scale) => switch (scale) {
  ResourceScale.day => DateTime(date.year, date.month, date.day),
  ResourceScale.week => DateTime(
    date.year,
    date.month,
    date.day,
  ).subtract(Duration(days: date.weekday - DateTime.monday)),
  ResourceScale.month => DateTime(date.year, date.month),
};
DateTime _nextBucket(DateTime date, ResourceScale scale) => switch (scale) {
  ResourceScale.day => date.add(const Duration(days: 1)),
  ResourceScale.week => date.add(const Duration(days: 7)),
  ResourceScale.month => DateTime(date.year, date.month + 1),
};
String _bucketLabel(DateTime date, ResourceScale scale) => switch (scale) {
  ResourceScale.day => '${date.month}月${date.day}日',
  ResourceScale.week => '${date.month}月${date.day}日起',
  ResourceScale.month => '${date.year}年${date.month}月',
};
bool _overlaps(DateTime a, DateTime b, DateTime c, DateTime d) =>
    a.isBefore(d) && c.isBefore(b);
DateTime? _periodStart(List<ProjectWorkPeriod> periods) =>
    periods.isEmpty ? null : _minDate(periods.map((p) => p.start));
DateTime? _periodFinish(List<ProjectWorkPeriod> periods) =>
    periods.isEmpty ? null : _maxDate(periods.map((p) => p.finish));
DateTime? _minDate(Iterable<DateTime> dates) {
  final list = dates.toList();
  return list.isEmpty ? null : list.reduce((a, b) => a.isBefore(b) ? a : b);
}

DateTime? _maxDate(Iterable<DateTime> dates) {
  final list = dates.toList();
  return list.isEmpty ? null : list.reduce((a, b) => a.isAfter(b) ? a : b);
}

double _sum(Iterable<double> values) =>
    values.fold(0, (sum, value) => sum + value);
double? _nullableSum(Iterable<double?> values) {
  final list = values.toList();
  return list.isEmpty || list.every((v) => v == null)
      ? null
      : _sum(list.whereType<double>());
}

bool _hasMixedUnknown(Iterable<double?> values) {
  final list = values.toList();
  return list.any((v) => v != null) && list.any((v) => v == null);
}

String resourceCsv(Iterable<ResourceRow> rows) {
  String quote(Object? value) =>
      '"${(value?.toString() ?? '').replaceAll('"', '""')}"';
  final data = <List<Object?>>[
    [
      '资源UID',
      '资源ID',
      '资源名称',
      '类型',
      '组',
      '最大单位(%)',
      '标准费率',
      '费率单位',
      '工时',
      '成本',
      '峰值负荷(%)',
      '工时部分数据',
      '成本部分数据',
    ],
    ...rows.map(
      (row) => [
        row.resource.uid,
        row.resource.id,
        row.resource.name,
        row.resource.type,
        row.resource.group,
        row.resource.maxUnits,
        row.resource.standardRate,
        row.resource.rateUnit,
        row.workHours,
        row.cost,
        row.peakLoad,
        row.workHoursPartial,
        row.costPartial,
      ],
    ),
  ];
  return '\uFEFF${data.map((row) => row.map(quote).join(',')).join('\r\n')}';
}
