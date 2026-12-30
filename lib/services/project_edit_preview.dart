import '../models/mpp_task_change.dart';
import '../models/project.dart';

class ProjectEditPreviewException implements Exception {
  const ProjectEditPreviewException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Applies a metadata/color/date edit to the in-memory project without invoking
/// the native MPP writer. Returns null when the change needs the full writer
/// (for example adds, deletes, hierarchy and relationship edits).
///
/// The result is a UI preview; the native writer still produces the verified
/// document when the user saves.
Project? applyTaskChangePreview(Project project, MppTaskChange change) {
  if (change.operation != MppTaskOperation.edit ||
      change.uid == null ||
      change.uid! <= 0 ||
      !change.hasChanges ||
      change.parentUid != null ||
      change.resources != null ||
      change.predecessors != null ||
      change.childUid != null ||
      change.child != null ||
      change.kind != null) {
    return null;
  }
  final index = project.tasks.indexWhere((task) => task.uid == change.uid);
  if (index < 0) return null;
  final task = project.tasks[index];
  // Summary dates and progress are derived by the native writer.
  if (task.summary &&
      (change.start != null ||
          change.finish != null ||
          change.progress != null)) {
    return null;
  }

  if (change.name != null && change.name!.trim().isEmpty) {
    throw const ProjectEditPreviewException('任务字段不符合 MPP 的日期、进度或文本限制。');
  }
  if ((change.name ?? '').contains('\u0000') ||
      (change.notes ?? '').contains('\u0000')) {
    throw const ProjectEditPreviewException('任务字段不符合 MPP 的日期、进度或文本限制。');
  }
  final progress = change.progress ?? task.progress;
  if (progress < 0 || progress > 100) {
    throw const ProjectEditPreviewException('任务字段不符合 MPP 的日期、进度或文本限制。');
  }
  final start = _day(change.start) ?? _day(task.start)!;
  final finish = _day(change.finish) ?? _day(task.finish)!;
  if (finish.isBefore(start)) {
    throw const ProjectEditPreviewException('任务字段不符合 MPP 的日期、进度或文本限制。');
  }
  if (task.milestone &&
      (change.start != null || change.finish != null) &&
      start != finish) {
    throw const ProjectEditPreviewException('任务字段不符合 MPP 的日期、进度或文本限制。');
  }
  final fontColor = change.fontColor == null
      ? task.fontColor
      : _color(change.fontColor!);
  final backgroundColor = change.backgroundColor == null
      ? task.backgroundColor
      : _color(change.backgroundColor!);
  final datesChanged = change.start != null || change.finish != null;
  final updatedTask = ProjectTask(
    id: task.id,
    uid: task.uid,
    parentUid: task.parentUid,
    resourceUids: task.resourceUids,
    name: change.name ?? task.name,
    start: start,
    finish: finish,
    progress: progress,
    level: task.level,
    summary: task.summary,
    milestone: task.milestone,
    critical: task.critical,
    resource: task.resource,
    predecessor: task.predecessor,
    notes: change.notes ?? task.notes,
    durationDays: datesChanged
        ? (task.milestone ? 0 : _workingDays(start, finish).toDouble())
        : task.durationDays,
    baselineStart: task.baselineStart,
    baselineFinish: task.baselineFinish,
    dependencies: task.dependencies,
    fontColor: fontColor,
    backgroundColor: backgroundColor,
  );

  final tasks = [...project.tasks];
  tasks[index] = updatedTask;
  if (datesChanged || change.progress != null) {
    _rollUpSummaries(tasks, updatedTask);
  }
  final references = change.name == null
      ? project.taskReferences
      : [
          for (final reference in project.taskReferences)
            reference.uid == updatedTask.uid
                ? ProjectTaskReference(
                    uid: reference.uid,
                    id: reference.id,
                    name: updatedTask.name,
                    parentUid: reference.parentUid,
                    summary: reference.summary,
                  )
                : reference,
        ];
  return Project(
    name: project.name,
    tasks: List.unmodifiable(tasks),
    isDemo: project.isDemo,
    sourceFormat: project.sourceFormat,
    skippedTasks: project.skippedTasks,
    mppFileType: project.mppFileType,
    resources: project.resources,
    taskReferences: List.unmodifiable(references),
    hasTaskOptions: project.hasTaskOptions,
    assignments: project.assignments,
    minutesPerDay: project.minutesPerDay,
    minutesPerWeek: project.minutesPerWeek,
    currencySymbol: project.currencySymbol,
  );
}

DateTime? _day(DateTime? value) =>
    value == null ? null : DateTime(value.year, value.month, value.day);

String? _color(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (!RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(trimmed)) {
    throw const ProjectEditPreviewException('任务字段不符合 MPP 的日期、进度或文本限制。');
  }
  return trimmed.toUpperCase();
}

int _workingDays(DateTime start, DateTime finish) {
  var days = 0;
  var cursor = start;
  while (!cursor.isAfter(finish)) {
    if (cursor.weekday <= DateTime.friday) days++;
    cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
  }
  return days == 0 ? 1 : days;
}

void _rollUpSummaries(List<ProjectTask> tasks, ProjectTask changed) {
  final byUid = <int, int>{};
  for (var i = 0; i < tasks.length; i++) {
    final uid = tasks[i].uid;
    if (uid != null) byUid[uid] = i;
  }
  final children = <int, List<int>>{};
  for (var i = 0; i < tasks.length; i++) {
    final parentUid = tasks[i].parentUid;
    if (parentUid != null && parentUid > 0) {
      children.putIfAbsent(parentUid, () => []).add(i);
    }
  }
  final visited = <int>{};
  var parentUid = changed.parentUid;
  while (parentUid != null && parentUid > 0 && visited.add(parentUid)) {
    final parentIndex = byUid[parentUid];
    if (parentIndex == null) break;
    final parent = tasks[parentIndex];
    if (parent.summary) {
      final leaves = <ProjectTask>[];
      void collect(int uid) {
        for (final childIndex in children[uid] ?? const <int>[]) {
          final child = tasks[childIndex];
          if (child.summary && child.uid != null) {
            collect(child.uid!);
          } else {
            leaves.add(child);
          }
        }
      }

      if (parent.uid != null) collect(parent.uid!);
      if (leaves.isNotEmpty) {
        var start = leaves.first.start;
        var finish = leaves.first.finish;
        var total = 0;
        for (final leaf in leaves) {
          if (leaf.start.isBefore(start)) start = leaf.start;
          if (leaf.finish.isAfter(finish)) finish = leaf.finish;
          total += leaf.progress;
        }
        final progress = (total / leaves.length).round().clamp(0, 100);
        tasks[parentIndex] = ProjectTask(
          id: parent.id,
          uid: parent.uid,
          parentUid: parent.parentUid,
          resourceUids: parent.resourceUids,
          name: parent.name,
          start: start,
          finish: finish,
          progress: progress,
          level: parent.level,
          summary: parent.summary,
          milestone: parent.milestone,
          critical: parent.critical,
          resource: parent.resource,
          predecessor: parent.predecessor,
          notes: parent.notes,
          durationDays: _workingDays(start, finish).toDouble(),
          baselineStart: parent.baselineStart,
          baselineFinish: parent.baselineFinish,
          dependencies: parent.dependencies,
          fontColor: parent.fontColor,
          backgroundColor: parent.backgroundColor,
        );
      }
    }
    parentUid = parent.parentUid;
  }
}
