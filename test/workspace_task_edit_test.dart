import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/mpp_task_change.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/models/task_column.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/services/mpp_edit_session.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_column_header.dart';

ProjectTask _task(
  int id,
  int uid,
  String name, {
  int level = 1,
  bool summary = false,
  DateTime? start,
  DateTime? finish,
  int progress = 20,
  String notes = '原备注',
}) {
  final firstDay = start ?? DateTime(2026, 3, 2);
  final lastDay = finish ?? DateTime(2026, 3, 4);
  return ProjectTask(
    id: id,
    uid: uid,
    name: name,
    start: firstDay,
    finish: lastDay,
    progress: progress,
    level: level,
    summary: summary,
    milestone: false,
    critical: false,
    resource: '现场组',
    predecessor: '',
    notes: notes,
    durationDays: (lastDay.difference(firstDay).inDays + 1).toDouble(),
    baselineStart: firstDay,
    baselineFinish: lastDay,
    dependencies: const [],
  );
}

Project _project(List<ProjectTask> tasks) => Project(
  name: '施工进度.mpp',
  tasks: List.unmodifiable(tasks),
  sourceFormat: 'MPP',
  mppFileType: 14,
);

MppSaveResult _result(List<ProjectTask> tasks) =>
    MppSaveResult(project: _project(tasks), sizeBytes: 4096);

Future<void> _pumpWorkspace(
  WidgetTester tester,
  List<ProjectTask> tasks, {
  Future<MppSaveResult> Function(MppTaskChange)? onTaskChange,
  Future<String?> Function()? onSaveDocument,
  VoidCallback? onHome,
  String? writeHint,
}) async {
  tester.view.physicalSize = const Size(1600, 1018);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  var project = _project(tasks);
  var dirty = false;
  await tester.pumpWidget(
    MaterialApp(
      theme: lensTheme(),
      home: StatefulBuilder(
        builder: (context, setState) => WorkspaceScreen(
          project: project,
          onHome: onHome ?? () {},
          onPick: () {},
          writeHint: writeHint,
          hasUnsavedChanges: dirty,
          onSaveDocument: onTaskChange == null
              ? null
              : () async {
                  final error = await (onSaveDocument ?? () async => null)();
                  if (error == null) setState(() => dirty = false);
                  return error;
                },
          onTaskChange: onTaskChange == null
              ? null
              : (change) async {
                  final result = await onTaskChange(change);
                  setState(() {
                    project = result.project;
                    dirty = true;
                  });
                  return result;
                },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _inDialog(Finder finder) =>
    find.descendant(of: find.byType(AlertDialog), matching: finder);

Finder _drawerText(String text) =>
    find.descendant(of: find.byType(Drawer), matching: find.text(text));

Finder _field(TaskColumn column) => _inDialog(
  find.byWidgetPredicate(
    (widget) =>
        widget is TextField && widget.decoration?.labelText == column.label,
  ),
);

Finder get _nameHeader => find.byWidgetPredicate(
  (widget) => widget is TaskColumnHeader && widget.column == TaskColumn.name,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<double> _resizeName(WidgetTester tester, double delta) async {
  final before = tester.getSize(_nameHeader).width;
  await tester.drag(
    find.byKey(const ValueKey('resize-name')),
    Offset(delta, 0),
  );
  await tester.pumpAndSettle();
  final after = tester.getSize(_nameHeader).width;
  expect(after, greaterThan(before));
  return after;
}

void main() {
  testWidgets(
    'add keeps the draft on save failure and updates both views on retry',
    (tester) async {
      const name = '现场巡检';
      const notes = '复核施工记录';
      const failure = '无法原子替换原文件。请检查目录权限、文件占用及文件系统。';
      final existing = _task(1, 101, '准备施工');
      final added = _task(
        2,
        210,
        name,
        start: DateTime(2026, 3, 5),
        finish: DateTime(2026, 3, 6),
        progress: 35,
        notes: notes,
      );
      final changes = <MppTaskChange>[];
      await _pumpWorkspace(
        tester,
        [existing],
        onTaskChange: (change) async {
          changes.add(change);
          if (changes.length == 1) throw const MppWriteException(failure);
          return _result([existing, added]);
        },
      );
      expect(find.text('可编辑'), findsOneWidget);
      await _tap(tester, find.text('甘特图'));
      await _tap(tester, find.text('保存说明 ›'));
      expect(
        _inDialog(find.textContaining('替换原 MPP 文件，不会自动创建备份。')),
        findsOneWidget,
      );
      await _tap(tester, _inDialog(find.text('知道了')));

      await _tap(tester, find.text('新增任务'));
      expect(_inDialog(find.text('新建任务')), findsOneWidget);
      await tester.enterText(_field(TaskColumn.name), name);
      await tester.enterText(_field(TaskColumn.start), '2026-03-05');
      await tester.enterText(_field(TaskColumn.finish), '2026-03-06');
      await tester.enterText(_field(TaskColumn.progress), '35');
      await tester.enterText(_field(TaskColumn.notes), notes);
      await _tap(tester, _inDialog(find.text('保存')));

      const command = {
        'operation': 'add',
        'name': name,
        'start': '2026-03-05',
        'finish': '2026-03-06',
        'progress': 35,
        'notes': notes,
      };
      expect(changes.single.toJson(), command);
      expect(_inDialog(find.text(failure)).hitTestable(), findsOneWidget);
      expect(
        tester.widget<TextField>(_field(TaskColumn.name)).controller!.text,
        name,
      );
      final chartRow = find.byKey(ValueKey('gantt-chart-${added.id}'));
      expect(chartRow, findsNothing);

      await _tap(tester, _inDialog(find.text('保存')));
      expect(changes.map((change) => change.toJson()), [command, command]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(existing.name), findsOneWidget);
      expect(find.text(name), findsOneWidget);
      expect(
        find
            .descendant(of: chartRow, matching: find.byType(InkWell))
            .hitTestable(),
        findsOneWidget,
      );
      expect(find.text('任务已新增，请点击顶部“保存”或按 Ctrl+S 写入原文件。'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);

      await _tap(tester, find.text('任务表'));
      expect(find.byType(TaskTableView), findsOneWidget);
      expect(find.text(name), findsOneWidget);
      expect(find.text(notes), findsOneWidget);
      expect(find.text('35%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'edit follows the selected UID and preserves filters, widths and folds',
    (tester) async {
      const uid = 303;
      final changes = <MppTaskChange>[];
      await _pumpWorkspace(
        tester,
        [
          _task(1, 101, 'Phase A', summary: true),
          _task(2, 102, 'Review nested', level: 2),
          _task(3, uid, 'Review draft'),
          _task(4, 404, 'Review peer'),
          _task(5, 505, 'Outside scope'),
        ],
        onTaskChange: (change) async {
          changes.add(change);
          // The peer takes the old selected ID; the summary is renumbered too.
          return _result([
            _task(1, 505, 'Outside scope'),
            _task(2, uid, 'Review final'),
            _task(3, 404, 'Review peer'),
            _task(4, 101, 'Phase A', summary: true),
            _task(5, 102, 'Review nested', level: 2),
          ]);
        },
      );
      await _tap(tester, find.text('甘特图'));
      final ganttWidth = await _resizeName(tester, 110);
      await _tap(tester, _nameHeader);
      await tester.enterText(
        find.byKey(const ValueKey('filter-text')),
        'Review',
      );
      await _tap(tester, find.text('应用'));
      expect(find.text('Outside scope'), findsNothing);
      expect(find.text('Review nested'), findsOneWidget);
      await _tap(tester, find.byTooltip('折叠所有阶段'));
      expect(find.text('Review nested'), findsNothing);

      await _tap(tester, find.text('任务表'));
      final tableWidth = await _resizeName(tester, 160);
      await _tap(tester, find.text('Review draft'));
      expect(_drawerText('ID 3').hitTestable(), findsOneWidget);
      await _tap(tester, _drawerText('编辑任务'));
      await tester.enterText(_field(TaskColumn.name), 'Review final');
      await _tap(tester, _inDialog(find.text('保存')));

      expect(changes.single.toJson(), {
        'operation': 'edit',
        'uid': uid,
        'name': 'Review final',
      });
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('任务已更新，请点击顶部“保存”或按 Ctrl+S 写入原文件。'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('Review final'), findsOneWidget);
      final table = tester.widget<TaskTableView>(find.byType(TaskTableView));
      expect(table.selectedId, 2);
      expect(table.collapsed, {4});
      expect(tester.getSize(_nameHeader).width, tableWidth);
      expect(find.text('任务名称筛选'), findsOneWidget);
      expect(find.text('Outside scope'), findsNothing);
      expect(find.text('Phase A'), findsOneWidget);
      expect(find.text('Review nested'), findsNothing);

      await _tap(tester, find.text('甘特图'));
      final gantt = tester.widget<GanttView>(find.byType(GanttView));
      expect(gantt.selectedId, 2);
      expect(tester.getSize(_nameHeader).width, ganttWidth);
      expect(find.text('Review final'), findsOneWidget);
      expect(find.text('Outside scope'), findsNothing);
      expect(find.text('Review nested'), findsNothing);
      await _tap(tester, find.byTooltip('展开所有阶段'));
      expect(find.text('Review nested'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'delete cancellation does not write and a failed delete can be retried',
    (tester) async {
      const failure = '无法访问原文件，请检查文件夹的权限。';
      final kept = _task(1, 101, '保留的任务');
      final removed = _task(2, 220, '待删除任务');
      final changes = <MppTaskChange>[];
      await _pumpWorkspace(
        tester,
        [kept, removed],
        onTaskChange: (change) async {
          changes.add(change);
          if (changes.length == 1) throw const MppWriteException(failure);
          return _result([kept]);
        },
      );
      await _tap(tester, find.text('任务表'));
      await _tap(tester, find.text(removed.name));
      await _tap(tester, _drawerText('删除任务'));
      expect(
        _inDialog(
          find.text(
            '确定删除「${removed.name}」？\n\n删除将先写入临时文件，点击顶部“保存”后才会替换原 MPP 文件。',
          ),
        ),
        findsOneWidget,
      );
      await _tap(tester, _inDialog(find.text('取消')));

      expect(changes, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      expect(_drawerText(removed.name).hitTestable(), findsOneWidget);
      await _tap(tester, _drawerText('删除任务'));
      await _tap(tester, _inDialog(find.text('删除')));

      const command = {'operation': 'delete', 'uid': 220};
      expect(changes.single.toJson(), command);
      expect(_inDialog(find.text(failure)).hitTestable(), findsOneWidget);
      expect(_drawerText(removed.name), findsOneWidget);
      await _tap(tester, _inDialog(find.text('删除')));

      expect(changes.map((change) => change.toJson()), [command, command]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('任务已删除，请点击顶部“保存”或按 Ctrl+S 写入原文件。'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
      expect(find.text(removed.name), findsNothing);
      expect(find.text(kept.name), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'deleting the only task leaves both views empty and can reopen the editor',
    (tester) async {
      final only = _task(1, 707, '唯一任务');
      final changes = <MppTaskChange>[];
      await _pumpWorkspace(
        tester,
        [only],
        onTaskChange: (change) async {
          changes.add(change);
          return _result([]);
        },
      );
      await _tap(tester, find.text(only.name));
      await _tap(tester, _drawerText('删除任务'));
      await _tap(tester, _inDialog(find.text('删除')));

      expect(changes.single.toJson(), {'operation': 'delete', 'uid': 707});
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('没有可显示的任务'), findsOneWidget);
      expect(find.byKey(const ValueKey('gantt-chart-1')), findsNothing);
      await _tap(tester, find.text('任务表'));
      expect(find.text('没有可显示的任务'), findsOneWidget);
      expect(find.text('暂无任务日期'), findsOneWidget);

      await _tap(tester, find.text('新增任务'));
      expect(_inDialog(find.text('新建任务')), findsOneWidget);
      expect(
        tester.widget<TextField>(_field(TaskColumn.name)).controller!.text,
        isEmpty,
      );
      await _tap(tester, _inDialog(find.text('取消')));
      expect(changes, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a read-only MPP workspace opens without editing controls', (
    tester,
  ) async {
    const hint = '无法获取原文件路径，请从桌面版打开本地 MPP 文件。';
    final task = _task(1, 801, '可查看的任务');
    await _pumpWorkspace(tester, [task], writeHint: hint);

    expect(find.text('只读'), findsWidgets);
    expect(find.text('新增任务'), findsNothing);
    await _tap(tester, find.text('甘特图'));
    await _tap(tester, find.text('只读说明 ›'));
    expect(_inDialog(find.text(hint)).hitTestable(), findsOneWidget);
    await _tap(tester, _inDialog(find.text('知道了')));
    await _tap(tester, find.text(task.name));
    expect(_drawerText('任务详情').hitTestable(), findsOneWidget);
    expect(_drawerText(task.name).hitTestable(), findsOneWidget);
    expect(_drawerText(hint), findsOneWidget);
    expect(_drawerText('编辑任务'), findsNothing);
    expect(_drawerText('删除任务'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('保存按钮仅在存在变更时显示，点击后写入原文件并隐藏', (tester) async {
    final task = _task(1, 909, '待修改任务');
    var saves = 0;
    await _pumpWorkspace(
      tester,
      [task],
      onTaskChange: (change) async => _result([_task(1, 909, '已修改任务')]),
      onSaveDocument: () async {
        saves++;
        return null;
      },
    );
    expect(find.text('保存'), findsNothing);
    await _tap(tester, find.text(task.name));
    await _tap(tester, _drawerText('编辑任务'));
    await tester.enterText(_field(TaskColumn.name), '已修改任务');
    await _tap(tester, _inDialog(find.text('保存')));

    expect(saves, 0);
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('保存'), findsOneWidget);
    await _tap(tester, find.text('保存'));
    expect(saves, 1);
    expect(find.text('保存'), findsNothing);
    expect(find.text('已保存到原文件。'), findsOneWidget);
  });

  testWidgets('Ctrl+S 触发保存', (tester) async {
    final task = _task(1, 919, '快捷键任务');
    var saves = 0;
    await _pumpWorkspace(
      tester,
      [task],
      onTaskChange: (change) async => _result([_task(1, 919, '已改名')]),
      onSaveDocument: () async {
        saves++;
        return null;
      },
    );
    expect(find.text('保存'), findsNothing);
    await _tap(tester, find.text(task.name));
    await _tap(tester, _drawerText('编辑任务'));
    await tester.enterText(_field(TaskColumn.name), '已改名');
    await _tap(tester, _inDialog(find.text('保存')));
    expect(find.text('保存'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(find.text('保存'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
