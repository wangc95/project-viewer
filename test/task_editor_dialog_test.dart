import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/models/mpp_task_change.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_editor_dialog.dart';

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

String _value(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

ProjectTask _task({
  int id = 7,
  int uid = 42,
  String name = '已安排的任务',
  bool summary = false,
  bool milestone = false,
  int? parentUid,
  List<int> resourceUids = const [],
  List<TaskDependency> dependencies = const [],
  String resource = '',
}) => ProjectTask(
  id: id,
  uid: uid,
  name: name,
  start: DateTime(2026, 3, 8, 8),
  finish: DateTime(2026, 3, milestone ? 8 : 9, 17),
  progress: 33,
  notes: ' 原备注 ',
  summary: summary,
  milestone: milestone,
  parentUid: parentUid,
  resourceUids: resourceUids,
  dependencies: dependencies,
  resource: resource,
);

Project _project({List<ProjectTask> tasks = const [], bool full = true}) =>
    Project(
      name: '施工.mpp',
      sourceFormat: 'MPP',
      hasTaskOptions: full,
      tasks: tasks,
      resources: const [
        ProjectResource(uid: 120, id: 12, name: '项目资源'),
        ProjectResource(uid: 121, id: 13, name: ''),
        ProjectResource(uid: 122, id: 14, name: '   '),
      ],
      taskReferences: const [
        ProjectTaskReference(
          uid: 900,
          id: 70,
          name: '未显示的汇总任务',
          parentUid: 0,
          summary: true,
        ),
        ProjectTaskReference(
          uid: 905,
          id: 71,
          name: '嵌套的汇总',
          parentUid: 900,
          summary: true,
        ),
        ProjectTaskReference(
          uid: 777,
          id: 9,
          name: '引用前置任务',
          parentUid: 900,
          summary: false,
        ),
      ],
    );

Future<void> _open(
  WidgetTester tester, {
  required Future<String?> Function(MppTaskChange) onSave,
  ProjectTask? task,
  Project? project,
  ValueChanged<bool?>? onClose,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: lensTheme(),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('en', 'US'), Locale('zh', 'CN')],
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final result = await showTaskEditor(
                context: context,
                fileName: '施工.mpp',
                onSave: onSave,
                task: task,
                project: project,
              );
              onClose?.call(result);
            },
            child: const Text('打开编辑器'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开编辑器'));
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String text) async {
  final field = _field(label);
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String label) =>
    _tap(tester, find.text(label));

Future<void> _select(
  WidgetTester tester,
  String currentLabel,
  String nextLabel,
) async {
  await _tapText(tester, currentLabel);
  final target = find.text(nextLabel);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      96,
      scrollable: find.byType(Scrollable).last,
    );
  }
  await _tap(tester, target.last);
}

Future<void> _save(WidgetTester tester) => _tapText(tester, '保存');

void main() {
  testWidgets('new task validates the draft and saves only valid values', (
    tester,
  ) async {
    final changes = <MppTaskChange>[];
    bool? result;
    await _open(
      tester,
      onSave: (change) async {
        changes.add(change);
        return null;
      },
      onClose: (value) => result = value,
    );
    expect(find.text('修改将缓存到文档旁的临时文件，点击顶栏“保存”后才会替换「施工.mpp」。'), findsOneWidget);
    expect(_value(tester, '完成百分比'), '0');
    final defaultStart = DateTime.parse(_value(tester, '开始日期'));
    final defaultFinish = DateTime.parse(_value(tester, '完成日期'));
    expect(defaultStart.isUtc, isFalse);
    expect(defaultFinish.isBefore(defaultStart), isFalse);

    await _save(tester);
    expect(find.text('任务名称不能为空。'), findsOneWidget);
    await _enter(tester, '任务名称', '  新任务  ');
    await _enter(tester, '开始日期', '2026-02-29');
    await _save(tester);
    expect(find.text('请输入有效日期，格式为 YYYY-MM-DD。'), findsOneWidget);
    await _enter(tester, '开始日期', '2028-02-29');
    await _enter(tester, '完成日期', '2028-02-28');
    await _save(tester);
    expect(find.text('完成日期不能早于开始日期。'), findsOneWidget);
    await _enter(tester, '完成日期', '2028-02-29');
    for (final invalid in ['10.5', '101']) {
      await _enter(tester, '完成百分比', invalid);
      await _save(tester);
      expect(find.text('完成百分比必须是 0 到 100 之间的整数。'), findsOneWidget);
    }
    expect(changes, isEmpty);

    await _enter(tester, '完成百分比', '100');
    await _save(tester);
    expect(result, isTrue);
    final change = changes.single;
    expect(change.operation, MppTaskOperation.add);
    expect(change.uid, isNull);
    expect(change.name, '新任务');
    expect(change.start, DateTime(2028, 2, 29));
    expect(change.finish, DateTime(2028, 2, 29));
    expect(change.progress, 100);
  });

  testWidgets('no-op stays open and an edit sends only changed fields', (
    tester,
  ) async {
    final changes = <MppTaskChange>[];
    await _open(
      tester,
      task: _task(),
      onSave: (change) async {
        changes.add(change);
        return null;
      },
    );
    expect(find.text('修改将缓存到文档旁的临时文件，点击顶栏“保存”后才会替换「施工.mpp」。'), findsOneWidget);
    expect(_value(tester, '备注'), ' 原备注 ');
    await _enter(tester, '完成百分比', '033');
    await _save(tester);
    expect(find.text('没有需要保存的更改。'), findsOneWidget);
    expect(changes, isEmpty);

    await _enter(tester, '完成日期', '2026-03-10');
    await _save(tester);
    final change = changes.single;
    expect(change.operation, MppTaskOperation.edit);
    expect(change.uid, 42);
    expect(change.start, isNull);
    expect(change.finish, DateTime(2026, 3, 10));
    expect(change.progress, isNull);
    expect(change.name, isNull);
    expect(change.notes, isNull);
  });

  testWidgets('summary edits can clear notes and rename only', (tester) async {
    final changes = <MppTaskChange>[];
    await _open(
      tester,
      task: _task(summary: true),
      onSave: (change) async {
        changes.add(change);
        return null;
      },
    );
    expect(find.text('开始日期'), findsNothing);
    expect(find.text('完成日期'), findsNothing);
    expect(find.text('完成百分比'), findsNothing);
    expect(find.text('字体颜色'), findsOneWidget);
    expect(find.text('背景颜色'), findsOneWidget);
    await _enter(tester, '任务名称', '汇总标题');
    await _enter(tester, '备注', '');
    await _save(tester);
    final change = changes.single;
    expect(change.name, '汇总标题');
    expect(change.notes, '');
    expect(change.start, isNull);
    expect(change.finish, isNull);
    expect(change.progress, isNull);
  });

  testWidgets('localized picker changes draft; milestone days must match', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = <MppTaskChange>[];
    await _open(
      tester,
      task: _task(milestone: true),
      onSave: (change) async {
        changes.add(change);
        return null;
      },
    );
    final picker = find.byTooltip('选择完成日期');
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    final dialog = find.byType(DatePickerDialog);
    expect(
      tester.widget<DatePickerDialog>(dialog).initialDate,
      DateTime(2026, 3, 8),
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text('10')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: dialog, matching: find.text('确定')));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    expect(_value(tester, '完成日期'), '2026-03-10');
    await _save(tester);
    expect(find.text('里程碑的开始日期和完成日期必须为同一天。'), findsOneWidget);
    expect(changes, isEmpty);

    await _enter(tester, '开始日期', '2026-03-10');
    await _save(tester);
    expect(changes.single.start, DateTime(2026, 3, 10));
    expect(changes.single.finish, DateTime(2026, 3, 10));
  });

  testWidgets('save locks a small editor until it can retry or succeed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final pending = Completer<String?>();
    var attempts = 0;
    var closed = false;
    bool? result;
    await _open(
      tester,
      task: _task(),
      onSave: (_) => ++attempts == 1 ? pending.future : Future.value(null),
      onClose: (value) {
        closed = true;
        result = value;
      },
    );
    await _enter(tester, '备注', '保留草稿');
    await tester.tap(find.text('保存'));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.widget<TextField>(_field('备注')).enabled, isFalse);
    expect(
      tester
          .widget<LensButton>(find.widgetWithText(LensButton, '取消'))
          .onPressed,
      isNull,
    );

    await tester.tapAt(const Offset(2, 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(closed, isFalse);
    expect(attempts, 1);
    expect(find.text('保存中…'), findsOneWidget);

    pending.complete('项目文件已被修改。');
    await tester.pumpAndSettle();
    expect(find.text('项目文件已被修改。').hitTestable(), findsOneWidget);
    expect(_value(tester, '备注'), '保留草稿');
    expect(closed, isFalse);
    await _save(tester);
    expect(attempts, 2);
    expect(result, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('idle editor can cancel or dismiss without saving', (
    tester,
  ) async {
    final results = <bool?>[];
    final changes = <MppTaskChange>[];
    for (final dismiss in <Future<void> Function()>[
      () => tester.tap(find.text('取消')),
      () => tester.tapAt(const Offset(2, 2)),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
    ]) {
      await _open(
        tester,
        onSave: (change) async {
          changes.add(change);
          return null;
        },
        onClose: results.add,
      );
      await dismiss();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }
    expect(results, [null, null, null]);
    expect(changes, isEmpty);
  });

  testWidgets(
    'parent picker uses the full outline and can explicitly move to root',
    (tester) async {
      final changes = <MppTaskChange>[];
      final task = _task(parentUid: 808);
      for (final destination in [0, 905]) {
        await _open(
          tester,
          task: task,
          project: _project(tasks: [task]),
          onSave: (change) async {
            changes.add(change);
            return null;
          },
        );
        expect(find.text('任务类型'), findsNothing);
        expect(find.text('未显示的任务（UID 808）'), findsOneWidget);
        await _tapText(tester, '父级任务');
        if (destination == 0) {
          await _tapText(tester, '顶层（无父级）');
        } else {
          await _enter(tester, '搜索任务名称、路径、ID 或 UID', '未显示的汇总任务');
          expect(find.widgetWithText(ListTile, '未显示的汇总任务'), findsOneWidget);
          await _tapText(tester, '嵌套的汇总（ID 71 · UID 905）');
        }
        await _save(tester);
        expect(changes.last.parentUid, destination);
        expect(changes.last.kind, isNull);
      }
      expect(changes.map((change) => change.uid), [42, 42]);
    },
  );

  testWidgets(
    'resource and predecessor pickers keep hidden UIDs and edit leads',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final changes = <MppTaskChange>[];
      final task = _task(
        parentUid: 0,
        resourceUids: const [990, 121],
        dependencies: const [
          TaskDependency(
            id: 17,
            uid: 991,
            type: 'FINISH_FINISH',
            lagValue: 25,
            lagUnit: 'ELAPSED_PERCENT',
          ),
        ],
      );
      await _open(
        tester,
        task: task,
        project: _project(tasks: [task]),
        onSave: (change) async {
          changes.add(change);
          return null;
        },
      );

      await _tapText(tester, '分配资源');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, '未显示的资源（UID 990）'),
            )
            .value,
        isTrue,
      );
      expect(find.text('项目资源（ID 12 · UID 120）'), findsOneWidget);
      expect(
        find.widgetWithText(CheckboxListTile, '（ID 13 · UID 121）'),
        findsNothing,
      );
      expect(
        find.widgetWithText(CheckboxListTile, '（ID 14 · UID 122）'),
        findsNothing,
      );
      await _enter(tester, '搜索资源或输入新资源名称', '项目资源');
      await _tapText(tester, '项目资源（ID 12 · UID 120）');
      expect(find.textContaining('新建并分配'), findsNothing);
      await _enter(tester, '搜索资源或输入新资源名称', '  新技术员  ');
      await _tapText(tester, '新建并分配「新技术员」');
      await _tapText(tester, '应用选择');

      await _tapText(tester, '前置任务');
      expect(find.text('未显示的任务（UID 991）'), findsWidgets);
      expect(find.text('完成 → 完成（FF） · 25 自然时间百分比'), findsOneWidget);
      await _enter(tester, '搜索任务名称、路径、ID 或 UID', '777');
      await _tapText(tester, '引用前置任务（ID 9 · UID 777）');
      await _tap(tester, find.byTooltip('编辑前置关系'));
      await _select(tester, '完成 → 开始（FS）', '开始 → 开始（SS）');
      await _enter(tester, '提前／滞后量', '1.5');
      await _tap(tester, find.byTooltip('切换提前或滞后'));
      expect(_value(tester, '提前／滞后量'), '-1.5');
      await _select(tester, '工作日', '自然小时');
      await _tapText(tester, '应用关系');
      await _tapText(tester, '应用选择');
      await _save(tester);

      final change = changes.single;
      expect(change.parentUid, isNull);
      expect(change.resources?.map((choice) => choice.toJson()), [
        {'uid': 990},
        {'uid': 121},
        {'uid': 120},
        {'name': '新技术员'},
      ]);
      expect(change.predecessors?.map((choice) => choice.toJson()), [
        {'uid': 991},
        {
          'uid': 777,
          'type': 'START_START',
          'lag': -1.5,
          'lagUnit': 'ELAPSED_HOURS',
        },
      ]);
    },
  );

  testWidgets(
    'a new summary and its newly created first child have separate fields',
    (tester) async {
      final changes = <MppTaskChange>[];
      const error = '此 MPP 文件不支持汇总任务的资源。';
      await _open(
        tester,
        project: _project(),
        onSave: (change) async {
          changes.add(change);
          return changes.length == 1 ? error : null;
        },
      );
      await _select(tester, '普通任务', '汇总任务');
      await _enter(tester, '任务名称', '新汇总');
      await _enter(tester, '备注', '汇总备注');
      await _save(tester);
      expect(find.text('子任务名称不能为空。'), findsOneWidget);
      expect(changes, isEmpty);

      await _enter(tester, '子任务名称', '首个子任务');
      await _enter(tester, '子任务开始日期', '2026-03-08');
      await _enter(tester, '子任务完成日期', '2026-03-09');
      await _enter(tester, '子任务完成百分比', '25');
      await _tapText(tester, '分配资源');
      await _tapText(tester, '项目资源（ID 12 · UID 120）');
      await _tapText(tester, '应用选择');
      await _tapText(tester, '子任务前置任务');
      await _enter(tester, '搜索任务名称、路径、ID 或 UID', '777');
      await _tapText(tester, '引用前置任务（ID 9 · UID 777）');
      await _tapText(tester, '应用选择');
      await _save(tester);
      expect(find.text(error).hitTestable(), findsOneWidget);
      expect(_value(tester, '子任务名称'), '首个子任务');
      await _save(tester);
      expect(changes, hasLength(2));
      final change = changes.last;
      expect(change.operation, MppTaskOperation.add);
      expect(change.kind, MppTaskKind.summary);
      expect(change.parentUid, 0);
      expect(change.notes, '汇总备注');
      expect(change.start, isNull);
      expect(change.finish, isNull);
      expect(change.progress, isNull);
      expect(change.resources?.single.uid, 120);
      expect(change.predecessors, isNull);
      expect(change.childUid, isNull);
      final child = change.child!;
      expect(child.operation, MppTaskOperation.add);
      expect(child.name, '首个子任务');
      expect(child.start, DateTime(2026, 3, 8));
      expect(child.finish, DateTime(2026, 3, 9));
      expect(child.progress, 25);
      expect(child.predecessors?.single.toJson(), {
        'uid': 777,
        'type': 'FINISH_START',
        'lag': 0,
        'lagUnit': 'DAYS',
      });
    },
  );

  testWidgets('a new summary can adopt a dated existing ordinary task by UID', (
    tester,
  ) async {
    final project = _project(
      tasks: [
        _task(id: 12, uid: 49, name: '现有普通任务', parentUid: 905),
        _task(id: 13, uid: 50, name: '现有汇总', summary: true),
      ],
    );
    final changes = <MppTaskChange>[];
    await _open(
      tester,
      project: project,
      onSave: (change) async {
        changes.add(change);
        return null;
      },
    );
    await _select(tester, '普通任务', '汇总任务');
    await _select(tester, '新建普通任务', '选择现有普通任务');
    await _enter(tester, '任务名称', '有现成子任务的汇总');
    await _save(tester);
    expect(find.text('请选择现有任务作为首个子任务。'), findsOneWidget);
    await _tapText(tester, '现有子任务');
    expect(find.textContaining('现有汇总（'), findsNothing);
    expect(find.textContaining('引用前置任务（'), findsNothing);
    await _tapText(tester, '现有普通任务（ID 12 · UID 49）');
    expect(
      find.textContaining('原父级「嵌套的汇总（ID 71 · UID 905）」可能变为普通任务'),
      findsOneWidget,
    );
    await _save(tester);
    final change = changes.single;
    expect(change.kind, MppTaskKind.summary);
    expect(change.parentUid, 0);
    expect(change.childUid, 49);
    expect(change.child, isNull);
  });

  testWidgets('partial relationship metadata never replaces legacy links', (
    tester,
  ) async {
    final task = _task(
      parentUid: 0,
      resource: '原来分配的资源',
      dependencies: const [TaskDependency(id: 777)],
    );
    final changes = <MppTaskChange>[];
    for (final full in [true, false]) {
      await _open(
        tester,
        task: task,
        project: _project(tasks: [task], full: full),
        onSave: (change) async {
          changes.add(change);
          return null;
        },
      );
      expect(find.text('分配资源'), full ? findsOneWidget : findsNothing);
      expect(
        find.text('原资源缺少 UID，保留现有分配。'),
        full ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('原前置任务无法按 UID 识别，保留现有关系。'),
        full ? findsOneWidget : findsNothing,
      );
      await _enter(tester, '备注', '保留原有关系');
      await _save(tester);
      expect(changes.last.resources, isNull);
      expect(changes.last.predecessors, isNull);
    }
  });
}
