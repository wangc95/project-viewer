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
          const MppTaskChange(operation: MppTaskOperation.delete, uid: 100),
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

  test('adds a local preview task and allows editing it before save', () {
    final project = _project([_task(1, 101, '准备施工')]);
    final added = applyTaskChangePreview(
      project,
      MppTaskChange(
        operation: MppTaskOperation.add,
        name: '新增任务',
        start: DateTime(2026, 3, 5),
        finish: DateTime(2026, 3, 9),
        progress: 10,
        notes: '新备注',
        fontColor: '#dc2626',
        backgroundColor: '#fef3c7',
      ),
      previewUid: -1,
    );
    expect(added, isNotNull);
    expect(added!.tasks, hasLength(2));
    final task = added.tasks.last;
    expect(task.id, 2);
    expect(task.uid, -1);
    expect(task.name, '新增任务');
    expect(task.start, DateTime(2026, 3, 5));
    expect(task.finish, DateTime(2026, 3, 9));
    expect(task.progress, 10);
    expect(task.notes, '新备注');
    expect(task.fontColor, '#DC2626');
    expect(task.backgroundColor, '#FEF3C7');
    expect(task.durationDays, 3);
    expect(task.level, 1);
    expect(task.summary, isFalse);
    expect(added.taskReferences.last.uid, -1);
    expect(added.taskReferences.last.name, '新增任务');

    final edited = applyTaskChangePreview(
      added,
      const MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: -1,
        name: '新增后改名',
        backgroundColor: '',
      ),
    );
    expect(edited, isNotNull);
    final renamed = edited!.tasks.singleWhere((item) => item.uid == -1);
    expect(renamed.name, '新增后改名');
    expect(renamed.backgroundColor, isNull);
    expect(
      edited.taskReferences.singleWhere((ref) => ref.uid == -1).name,
      '新增后改名',
    );
  });

  test(
    'leaves complex adds to the native writer and validates simple adds',
    () {
      final project = _project([_task(1, 101, '准备施工')]);
      MppTaskChange add({
        MppTaskKind? kind,
        int? parentUid,
        List<MppPredecessorChoice>? predecessors,
      }) => MppTaskChange(
        operation: MppTaskOperation.add,
        name: '新增',
        start: DateTime(2026, 3, 5),
        finish: DateTime(2026, 3, 6),
        progress: 0,
        kind: kind,
        parentUid: parentUid,
        predecessors: predecessors,
      );
      expect(
        applyTaskChangePreview(
          project,
          add(kind: MppTaskKind.summary),
          previewUid: -1,
        ),
        isNull,
      );
      expect(
        applyTaskChangePreview(project, add(parentUid: 101), previewUid: -1),
        isNull,
      );
      expect(
        applyTaskChangePreview(
          project,
          add(predecessors: const [MppPredecessorChoice(uid: 101)]),
          previewUid: -1,
        ),
        isNull,
      );
      expect(applyTaskChangePreview(project, add(), previewUid: null), isNull);
      expect(
        () => applyTaskChangePreview(
          project,
          const MppTaskChange(operation: MppTaskOperation.add, name: '缺少日期'),
          previewUid: -1,
        ),
        throwsA(isA<ProjectEditPreviewException>()),
      );
      expect(
        () => applyTaskChangePreview(
          project,
          const MppTaskChange(
            operation: MppTaskOperation.add,
            name: ' ',
            progress: 0,
          ),
          previewUid: -1,
        ),
        throwsA(isA<ProjectEditPreviewException>()),
      );
    },
  );

  test('translates temporary task UIDs but leaves resource UIDs alone', () {
    final translated = translateTaskChangeUids(
      {
        'operation': 'edit',
        'uid': -1,
        'parentUid': -1,
        'childUid': -2,
        'predecessors': [
          {'uid': -1, 'type': 'FINISH_START'},
          {'uid': 101},
        ],
        'child': {'operation': 'add', 'parentUid': -1},
        'resources': [
          {'uid': -1},
        ],
      },
      {-1: 500, -2: 600},
    );
    expect(translated['uid'], 500);
    expect(translated['parentUid'], 500);
    expect(translated['childUid'], 600);
    expect(translated['predecessors'], [
      {'uid': 500, 'type': 'FINISH_START'},
      {'uid': 101},
    ]);
    expect(translated['child'], {'operation': 'add', 'parentUid': 500});
    expect(translated['resources'], [
      {'uid': -1},
    ]);
  });

  test('deletes a leaf task in the preview and rolls up its summary', () {
    final project = Project(
      name: '施工进度.mpp',
      sourceFormat: 'MPP',
      mppFileType: 14,
      resources: const [ProjectResource(uid: 1, id: 1, name: '现场组')],
      assignments: const [
        ProjectAssignment(resourceUid: 1, taskUid: 101),
        ProjectAssignment(resourceUid: 1, taskUid: 102),
      ],
      taskReferences: const [
        ProjectTaskReference(
          uid: 100,
          id: 1,
          name: '阶段',
          parentUid: 0,
          summary: true,
        ),
        ProjectTaskReference(
          uid: 101,
          id: 2,
          name: '任务一',
          parentUid: 100,
          summary: false,
        ),
        ProjectTaskReference(
          uid: 102,
          id: 3,
          name: '任务二',
          parentUid: 100,
          summary: false,
        ),
      ],
      tasks: List.unmodifiable([
        _task(
          1,
          100,
          '阶段',
          summary: true,
          start: DateTime(2026, 3, 2),
          finish: DateTime(2026, 3, 9),
          progress: 50,
        ),
        _task(
          2,
          101,
          '任务一',
          parentUid: 100,
          start: DateTime(2026, 3, 2),
          finish: DateTime(2026, 3, 4),
          progress: 20,
        ),
        _task(
          3,
          102,
          '任务二',
          parentUid: 100,
          start: DateTime(2026, 3, 2),
          finish: DateTime(2026, 3, 9),
          progress: 80,
        ),
      ]),
    );
    final updated = applyTaskChangePreview(
      project,
      const MppTaskChange(operation: MppTaskOperation.delete, uid: 102),
    );
    expect(updated, isNotNull);
    expect(updated!.tasks.map((task) => task.uid), [100, 101]);
    expect(updated.taskReferences.map((ref) => ref.uid), [100, 101]);
    expect(updated.assignments.map((item) => item.taskUid), [101]);
    final summary = updated.tasks.singleWhere((task) => task.uid == 100);
    expect(summary.finish, DateTime(2026, 3, 4));
    expect(summary.progress, 20);
  });

  test(
    'leaves summary, child and referenced task deletes to the native writer',
    () {
      final project = _project([
        _task(1, 100, '阶段', summary: true),
        _task(2, 101, '任务一', parentUid: 100),
        ProjectTask(
          id: 3,
          uid: 102,
          name: '后续任务',
          start: DateTime(2026, 3, 2),
          finish: DateTime(2026, 3, 4),
          dependencies: const [TaskDependency(id: 2, uid: 101)],
        ),
      ]);
      expect(
        applyTaskChangePreview(
          project,
          const MppTaskChange(operation: MppTaskOperation.delete, uid: 100),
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
            operation: MppTaskOperation.delete,
            uid: 101,
            name: '带字段的删除',
          ),
        ),
        isNull,
      );
    },
  );

  test('add, edit and delete previews cancel out for an unsaved task', () {
    final project = _project([_task(1, 101, '准备施工')]);
    final added = applyTaskChangePreview(
      project,
      MppTaskChange(
        operation: MppTaskOperation.add,
        name: '临时任务',
        start: DateTime(2026, 3, 5),
        finish: DateTime(2026, 3, 6),
        progress: 0,
      ),
      previewUid: -1,
    )!;
    final edited = applyTaskChangePreview(
      added,
      const MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: -1,
        name: '临时任务改名',
      ),
    )!;
    final deleted = applyTaskChangePreview(
      edited,
      const MppTaskChange(operation: MppTaskOperation.delete, uid: -1),
    )!;
    expect(deleted.tasks.map((task) => task.uid), [101]);
    expect(deleted.taskReferences.map((ref) => ref.uid), [101]);
  });
}
