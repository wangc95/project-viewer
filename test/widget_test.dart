import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mpp_viewer/main.dart';
import 'package:mpp_viewer/models/project.dart';
import 'package:mpp_viewer/screens/gantt_view.dart';
import 'package:mpp_viewer/screens/workspace_screen.dart';
import 'package:mpp_viewer/widgets/design_system.dart';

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
    await tester.pumpWidget(const ProjectLensApp());
    await tester.pumpAndSettle();
    expect(find.text('打开 .mpp，即刻读懂项目全貌'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('查看示例项目'));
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
      expect(find.text('详细设计评审'), findsOneWidget);
      expect(find.text('需求调研与现状分析'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small screens scroll without layout overflow', (tester) async {
    await desktop(tester, size: const Size(390, 844));
    await tester.pumpWidget(const ProjectLensApp());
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
