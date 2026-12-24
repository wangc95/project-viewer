import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:project_viewer/models/mpp_task_change.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/services/mpp_edit_session.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/task_color_picker.dart';

ProjectTask _task({
  int id = 1,
  int? uid = 10,
  String name = '着色任务',
  String? fontColor,
  String? backgroundColor,
}) => ProjectTask(
  id: id,
  uid: uid,
  name: name,
  start: DateTime(2026, 3, 2),
  finish: DateTime(2026, 3, 4),
  progress: 50,
  durationDays: 3,
  fontColor: fontColor,
  backgroundColor: backgroundColor,
);

void main() {
  test('Project.fromMppJson parses and validates task color fields', () {
    final json = jsonEncode({
      'schemaVersion': 1,
      'tasks': [
        {
          'id': 1,
          'uid': 10,
          'name': 'Colored',
          'start': '2026-03-02T08:00:00',
          'finish': '2026-03-04T17:00:00',
          'fontColor': '#dc2626',
          'backgroundColor': '#fef3c7',
        },
      ],
    });
    final project = Project.fromMppJson(json, 'colors.mpp');
    expect(project.tasks.single.fontColor, '#DC2626');
    expect(project.tasks.single.backgroundColor, '#FEF3C7');

    final bad = jsonEncode({
      'schemaVersion': 1,
      'tasks': [
        {
          'id': 1,
          'uid': 10,
          'name': 'Bad',
          'start': '2026-03-02T08:00:00',
          'finish': '2026-03-04T17:00:00',
          'fontColor': 'red',
        },
      ],
    });
    expect(() => Project.fromMppJson(bad, 'bad.mpp'), throwsFormatException);
  });

  test('MppTaskChange tracks fontColor and backgroundColor changes', () {
    const empty = MppTaskChange(operation: MppTaskOperation.edit, uid: 10);
    expect(empty.hasChanges, isFalse);

    const colored = MppTaskChange(
      operation: MppTaskOperation.edit,
      uid: 10,
      fontColor: '#DC2626',
      backgroundColor: '#FEF3C7',
    );
    expect(colored.hasChanges, isTrue);
    expect(colored.toJson(), {
      'operation': 'edit',
      'uid': 10,
      'fontColor': '#DC2626',
      'backgroundColor': '#FEF3C7',
    });

    const cleared = MppTaskChange(
      operation: MppTaskOperation.edit,
      uid: 10,
      fontColor: '',
    );
    expect(cleared.hasChanges, isTrue);
    expect(cleared.toJson(), {
      'operation': 'edit',
      'uid': 10,
      'fontColor': '',
    });
  });

  testWidgets(
    'task table renders custom font and background colors and opens quick color dialog',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final changes = <MppTaskChange>[];
      var current = Project(
        name: 'colored.mpp',
        sourceFormat: 'MPP',
        mppFileType: 14,
        tasks: [
          _task(fontColor: '#DC2626', backgroundColor: '#FEF3C7'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: lensTheme(),
          home: StatefulBuilder(
            builder: (context, setState) => WorkspaceScreen(
              project: current,
              onHome: () {},
              onPick: () {},
              onTaskChange: (change) async {
                changes.add(change);
                final next = Project(
                  name: current.name,
                  sourceFormat: 'MPP',
                  mppFileType: 14,
                  tasks: [
                    _task(
                      fontColor: change.fontColor == null
                          ? current.tasks.single.fontColor
                          : (change.fontColor!.isEmpty
                                ? null
                                : change.fontColor),
                      backgroundColor: change.backgroundColor == null
                          ? current.tasks.single.backgroundColor
                          : (change.backgroundColor!.isEmpty
                                ? null
                                : change.backgroundColor),
                    ),
                  ],
                );
                setState(() => current = next);
                return MppSaveResult(project: next, sizeBytes: 100);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Task table is the default first tab.
      expect(find.byType(TaskTableView), findsOneWidget);
      final nameText = tester.widget<Text>(find.text('着色任务'));
      expect(nameText.style?.color, const Color(0xFFDC2626));

      final rowMaterial = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('着色任务'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(rowMaterial.color, const Color(0xFFFEF3C7));

      // Quick row action button opens the color dialog.
      await tester.tap(find.byTooltip('设置字体和背景颜色'));
      await tester.pumpAndSettle();
      expect(find.text('设置任务颜色'), findsOneWidget);

      await tester.tap(find.byTooltip('蓝色 (#1D4ED8)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('浅绿 (#DCFCE7)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(changes.single.toJson(), {
        'operation': 'edit',
        'uid': 10,
        'fontColor': '#1D4ED8',
        'backgroundColor': '#DCFCE7',
      });
      expect(
        tester.widget<Text>(find.text('着色任务')).style?.color,
        const Color(0xFF1D4ED8),
      );

      // Right-click context menu also opens the color dialog.
      final center = tester.getCenter(find.text('着色任务'));
      await tester.tapAt(center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('设置字体和背景颜色'), findsOneWidget);
      await tester.tap(find.text('设置字体和背景颜色'));
      await tester.pumpAndSettle();
      expect(find.text('设置任务颜色'), findsOneWidget);

      // Clearing both colors sends empty strings.
      await tester.tap(find.byTooltip('默认（清除字体颜色）'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('默认（清除背景颜色）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(changes.last.toJson(), {
        'operation': 'edit',
        'uid': 10,
        'fontColor': '',
        'backgroundColor': '',
      });
    },
  );

  test('normalizeTaskColor and parseTaskColor handle valid and invalid inputs', () {
    expect(normalizeTaskColor('#1a2b3c'), '#1A2B3C');
    expect(normalizeTaskColor('1a2b3c'), '#1A2B3C');
    expect(normalizeTaskColor('#123'), isNull);
    expect(parseTaskColor('#DC2626'), const Color(0xFFDC2626));
    expect(parseTaskColor('invalid'), isNull);
    expect(formatTaskColor(const Color(0xFF1A2B3C)), '#1A2B3C');
  });

  testWidgets(
    'custom color palette picks a color and adds it to the quick-select area',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      TaskColorPaletteStore.reset();
      addTearDown(TaskColorPaletteStore.reset);

      String? fontColor;
      String? bgColor;

      await tester.pumpWidget(
        MaterialApp(
          theme: lensTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  TaskColorField(
                    label: '字体颜色',
                    kind: TaskColorKind.font,
                    value: fontColor,
                    presets: taskFontColorPresets,
                    onChanged: (value) => setState(() => fontColor = value),
                  ),
                  TaskColorField(
                    label: '背景颜色',
                    kind: TaskColorKind.background,
                    value: bgColor,
                    presets: taskBackgroundColorPresets,
                    onChanged: (value) => setState(() => bgColor = value),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open custom palette for font color.
      await tester.tap(find.byTooltip('打开自定义调色盘选择字体颜色'));
      await tester.pumpAndSettle();
      expect(find.text('自定义字体颜色'), findsOneWidget);

      // Drag SV box & Hue bar to verify interactive palette controls work.
      await tester.tap(find.byKey(const ValueKey('palette-hue-bar')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('palette-sv-box')));
      await tester.pumpAndSettle();

      // Enter an exact custom hex color in the palette dialog and confirm.
      await tester.enterText(
        find.byKey(const ValueKey('palette-hex-input')),
        '#2563EB',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      expect(fontColor, '#2563EB');
      // Custom color is now in the font quick-select area.
      expect(find.byTooltip('自定义 (#2563EB)'), findsOneWidget);

      // Switch to default, then click the newly added quick-select swatch.
      await tester.tap(find.byTooltip('默认（清除字体颜色）'));
      await tester.pumpAndSettle();
      expect(fontColor, isNull);

      await tester.tap(find.byTooltip('自定义 (#2563EB)'));
      await tester.pumpAndSettle();
      expect(fontColor, '#2563EB');

      // Verify persistence in SharedPreferences.
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList('task_custom_font_colors_v1'),
        ['#2563EB'],
      );
      // Background quick-select list stays separate.
      expect(prefs.getStringList('task_custom_background_colors_v1'), isNull);
    },
  );
}
