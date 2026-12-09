import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/screens/resource_view.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/design_system.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 1018),
    Project? project,
    bool workspace = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: workspace
            ? WorkspaceScreen(
                project: project ?? Project.demo(),
                onHome: () {},
                onPick: () {},
              )
            : Scaffold(
                body: ResourceView(
                  project: project ?? Project.demo(),
                  onSelectTask: (_) {},
                ),
              ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('workspace opens resources and linked task details', (
    tester,
  ) async {
    await open(tester, workspace: true);
    await tester.tap(find.text('资源', skipOffstage: false).first);
    await tester.pumpAndSettle();
    expect(find.byType(ResourceView), findsOneWidget);
    expect(find.text('导出资源表'), findsOneWidget);
    await tester.tap(find.text('张涛').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('项目章程与干系人识别'));
    await tester.pumpAndSettle();
    expect(find.text('任务详情'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resource search, overload filter and all-resource reset work', (
    tester,
  ) async {
    await open(tester);
    final state = tester.state<ResourceViewState>(find.byType(ResourceView));
    await tester.enterText(find.byType(TextField), '王磊');
    await tester.pumpAndSettle();
    expect(state.rows.map((r) => r.resource.name), ['王磊']);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('筛选资源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('李娜').last);
    await tester.pumpAndSettle();
    expect(state.rows.single.resource.name, '李娜');
    await tester.tap(find.byTooltip('筛选资源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部资源').last);
    await tester.pumpAndSettle();
    expect(state.resourceUid, isNull);
    expect(state.rows.length, greaterThan(1));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(state.overallocatedOnly, isTrue);
    expect(state.rows.every((row) => row.overloaded), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('usage changes time scale and pages through long projects', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('资源使用状况'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日', skipOffstage: false));
    await tester.pumpAndSettle();
    final state = tester.state<ResourceViewState>(find.byType(ResourceView));
    await tester.tap(find.text('下一段'));
    await tester.pumpAndSettle();
    expect(state.bucketOffset, 24);
    await tester.tap(find.text('上一段'));
    await tester.pumpAndSettle();
    expect(state.bucketOffset, 0);
    await tester.tap(find.text('资源图表'));
    await tester.pumpAndSettle();
    expect(find.text('资源负荷对比'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resource views fit narrow windows', (tester) async {
    await open(tester, size: const Size(390, 844));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('资源使用状况'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('资源图表'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty resource project renders all views', (tester) async {
    await open(
      tester,
      project: const Project(name: 'empty', tasks: []),
    );
    expect(find.text('没有匹配的资源'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('资源使用状况'));
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的资源'), findsOneWidget);
    await tester.tap(find.text('资源图表'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
