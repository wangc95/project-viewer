import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/gantt_view.dart';
import 'package:project_viewer/screens/task_table_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/screens/welcome_screen.dart';
import 'package:project_viewer/services/recent_documents.dart';
import 'package:project_viewer/widgets/design_system.dart';

import 'support/app_updates.dart';

void main() {
  Future<void> desktop(
    WidgetTester tester, {
    Size size = const Size(1440, 1018),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('welcome opens demo, table search and task details work', (
    tester,
  ) async {
    await desktop(tester);
    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开 .mpp，即刻读懂项目全貌'), findsOneWidget);
    expect(find.text('打开文件'), findsNothing);
    expect(find.text('浏览本地文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('查看示例项目'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskTableView), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('任务表')).dx,
      lessThan(tester.getTopLeft(find.text('甘特图')).dx),
    );
    await tester.tap(find.text('甘特图'));
    await tester.pumpAndSettle();
    expect(find.byType(GanttView), findsOneWidget);
    expect(tester.getBottomRight(find.text('正式上线')).dy, lessThan(982));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '接口联调');
    await tester.pumpAndSettle();
    expect(find.text('接口联调与数据迁移'), findsOneWidget);
    expect(find.text('用户培训与操作手册'), findsNothing);
    await tester.tap(find.text('接口联调与数据迁移'));
    await tester.pumpAndSettle();
    expect(find.text('任务详情'), findsOneWidget);
    expect(find.text('关键路径 · 关注接口依赖'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('关闭任务详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回欢迎页'));
    await tester.pumpAndSettle();
    expect(find.text('浏览本地文件'), findsOneWidget);
  });

  testWidgets(
    'welcome shows real recent files and right-aligns window controls',
    (tester) async {
      await desktop(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final recent = RecentDocument(
        path: '/projects/launch.xml',
        name: 'launch.xml',
        openedAt: DateTime(2026, 12, 3, 10),
        sizeBytes: 1024 * 1024,
        taskCount: 17,
        progress: 35,
        start: DateTime(2026, 1, 2),
        finish: DateTime(2026, 2, 3),
      );
      RecentDocument? opened;
      await tester.pumpWidget(
        MaterialApp(
          theme: lensTheme(),
          home: Scaffold(
            body: WelcomeScreen(
              onOpenDemo: () {},
              onPick: () {},
              onDrop: (_, _) async {},
              recentDocuments: [recent],
              onOpenRecent: (document) async => opened = document,
              showWindowControls: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('launch.xml'), findsOneWidget);
      expect(find.text('17 任务'), findsOneWidget);
      expect(find.text('35%'), findsOneWidget);
      expect(find.text('最近项目'), findsNothing);
      expect(find.text('项目模板'), findsNothing);
      expect(tester.getTopRight(find.byTooltip('关闭')).dx, greaterThan(1360));
      await tester.tap(find.text('launch.xml'));
      await tester.pumpAndSettle();
      expect(opened?.path, recent.path);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phase collapse and critical task filtering retain aligned chart rows',
    (tester) async {
      await desktop(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: lensTheme(),
          home: WorkspaceScreen(
            project: Project.demo(),
            onHome: () {},
            onPick: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('项目章程与干系人识别'), findsOneWidget);
      await tester.tap(find.byTooltip('折叠所有阶段'));
      await tester.pumpAndSettle();
      expect(find.text('项目章程与干系人识别'), findsNothing);
      expect(find.text('项目启动与规划'), findsOneWidget);
      await tester.tap(find.byTooltip('筛选任务'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关键任务').last);
      await tester.pumpAndSettle();
      expect(find.text('详细设计评审'), findsNothing);
      await tester.tap(find.byTooltip('展开所有阶段'));
      await tester.pumpAndSettle();
      expect(find.text('详细设计评审'), findsOneWidget);
      expect(find.text('需求调研与现状分析'), findsNothing);
      await tester.tap(find.byTooltip('折叠所有阶段'));
      await tester.pumpAndSettle();
      expect(find.text('详细设计评审'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('task table fills the workspace content area', (tester) async {
    await desktop(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: WorkspaceScreen(
          project: Project.demo(),
          onHome: () {},
          onPick: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    final table = find.byType(TaskTableView);
    final bounds = tester.getRect(table);
    expect(bounds.left, 0);
    expect(bounds.right, 1440);
    final header = find.descendant(
      of: table,
      matching: find.byWidgetPredicate(
        (widget) => widget is Container && widget.constraints?.maxHeight == 42,
      ),
    );
    expect(tester.getRect(header).topLeft, bounds.topLeft);
    final list = find.descendant(of: table, matching: find.byType(ListView));
    expect(tester.getRect(list).bottom, bounds.bottom);
    expect(tester.getRect(list).left, bounds.left);
    expect(tester.getRect(list).right, bounds.right);
    expect(tester.takeException(), isNull);
  });

  testWidgets('small screens scroll without layout overflow', (tester) async {
    await desktop(tester, size: const Size(390, 844));
    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('查看示例项目'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
