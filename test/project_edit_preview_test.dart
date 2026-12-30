import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/mpp_task_change.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/services/project_edit_preview.dart';

ProjectTask _task(
  int id,
  int uid,
  String name, {
  int? parentUid,
  bool summary = false,
  DateTime? start,
  DateTime? finish,
  int progress = 20,
  String? fontColor,
  String? backgroundColor,
}) => ProjectTask(
  id: id,
  uid: uid,
  parentUid: parentUid,
  name: name,
  start: start ?? DateTime(2026, 3, 2),
  finish: finish ?? DateTime(2026, 3, 4),
  progress: progress,
  level: parentUid == null ? 1 : 2,
  summary: summary,
  resource: '现场组',
  notes: '原备注',
  durationDays: 3,
  fontColor: fontColor,
  backgroundColor: backgroundColor,
);

Project _project(List<ProjectTask> tasks) => Project(
  name: '施工进度.mpp',
  tasks: List.unmodifiable(tasks),
  sourceFormat: 'MPP',
  mppFileType: 14,
  taskReferences: List.unmodifiable([
    for (final task in tasks)
      if (task.uid != null)
        ProjectTaskReference(
          uid: task.uid!,
          id: task.id,
          name: task.name,
          parentUid: task.parentUid ?? 0,
          summary: task.summary,
        ),
  ]),
);

void main() {
  test('applies color edits and normalizes or clears colors', () {
    final project = _project([_task(1, 101, '准备施工')]);
    final updated = applyTaskChangePreview(
      project,
      const MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: 101,
        fontColor: '#dc2626',
        backgroundColor: '',
      ),
    );
    expect(updated, isNotNull);
    final task = updated!.tasks.single;
    expect(task.fontColor, '#DC2626');
    expect(task.backgroundColor, isNull);
    expect(task.name, '准备施工');
    expect(task.notes, '原备注');
    expect(identical(project.tasks.single, task), isFalse);
  });

  test('applies name, notes, dates and progress and rolls up summaries', () {
    final project = _project([
      _task(
        1,
        100,
        '阶段',
        summary: true,
        start: DateTime(2026, 3, 2),
        finish: DateTime(2026, 3, 4),
        progress: 20,
      ),
      _task(
        2,
        101,
        '准备施工',
        parentUid: 100,
        start: DateTime(2026, 3, 2),
        finish: DateTime(2026, 3, 4),
        progress: 20,
      ),
      _task(
        3,
        102,
        '验收',
        parentUid: 100,
        start: DateTime(2026, 3, 2),
        finish: DateTime(2026, 3, 4),
        progress: 20,
      ),
    ]);
    final updated = applyTaskChangePreview(
      project,
      MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: 101,
        name: '准备施工（调整）',
        notes: '新备注',
        start: DateTime(2026, 3, 5),
        finish: DateTime(2026, 3, 9),
        progress: 80,
      ),
    );
    expect(updated, isNotNull);
    final edited = updated!.tasks.singleWhere((task) => task.uid == 101);
    expect(edited.name, '准备施工（调整）');
    expect(edited.notes, '新备注');
    expect(edited.start, DateTime(2026, 3, 5));
    expect(edited.finish, DateTime(2026, 3, 9));
    expect(edited.progress, 80);
    expect(edited.durationDays, 3);
    final summary = updated.tasks.singleWhere((task) => task.uid == 100);
    expect(summary.start, DateTime(2026, 3, 2));
    expect(summary.finish, DateTime(2026, 3, 9));
    expect(summary.progress, 50);
    expect(
      updated.taskReferences.singleWhere((ref) => ref.uid == 101).name,
      '准备施工（调整）',
    );
  });

  test(
    'leaves structural and summary schedule changes to the native writer',
    () {
      final project = _project([
        _task(1, 100, '阶段', summary: true, progress: 20),
        _task(2, 101, '任务', parentUid: 100),
      ]);
      expect(
        applyTaskChangePreview(
          project,
          const MppTaskChange(operation: MppTaskOperation.add, name: '新增'),
        ),
        isNull,
      );
      expect(
        applyTaskChangePreview(
          project,
          const MppTaskChange(operation: MppTaskOperation.delete, uid: 101),
        ),
        isNull,
      );
      expect(
        applyTaskChangePreview(
          project,
          const MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: 101,
            parentUid: 0,
          ),
        ),
        isNull,
      );
      expect(
        applyTaskChangePreview(
          project,
          const MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: 100,
            progress: 40,
          ),
        ),
        isNull,
      );
      expect(
        applyTaskChangePreview(
          project,
          const MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: 999,
            name: '不存在',
          ),
        ),
        isNull,
      );
    },
  );

  test('rejects invalid preview values with the writer error message', () {
    final project = _project([_task(1, 101, '准备施工')]);
    for (final change in [
      const MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: 101,
        name: '   ',
      ),
      const MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: 101,
        progress: 120,
      ),
      MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: 101,
        start: DateTime(2026, 3, 6),
        finish: DateTime(2026, 3, 4),
      ),
      const MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: 101,
        fontColor: 'red',
      ),
    ]) {
      expect(
        () => applyTaskChangePreview(project, change),
        throwsA(
          isA<ProjectEditPreviewException>().having(
            (error) => error.message,
            'message',
            '任务字段不符合 MPP 的日期、进度或文本限制。',
          ),
        ),
      );
    }
  });
}
