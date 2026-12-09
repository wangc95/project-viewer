import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/release_notes_view.dart';

Future<void> _pump(
  WidgetTester tester,
  String markdown, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: lensTheme(brightness: brightness),
      home: Scaffold(
        body: SizedBox(
          width: 420,
          child: ReleaseNotesView(markdown),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders headings, emphasis and lists without markup', (
    tester,
  ) async {
    await _pump(
      tester,
      '## 更新内容\n\n### 新增\n\n- 新增**任务编辑**\n- 支持 `MPP` 文件\n'
      '\n1. 第一步\n2. 第二步\n',
    );
    expect(find.text('更新内容'), findsOneWidget);
    expect(find.text('新增'), findsOneWidget);
    // Markup characters must not reach the rendered text.
    for (final markup in ['##', '###', '**', '`']) {
      expect(find.textContaining(markup), findsNothing);
    }
    expect(find.textContaining('新增任务编辑'), findsOneWidget);
    expect(find.textContaining('支持 MPP 文件'), findsOneWidget);
    expect(find.textContaining('第一步'), findsOneWidget);
    // List markers are drawn by the view, not taken from the glyph font.
    expect(find.text('1.'), findsOneWidget);
    expect(find.byType(Container), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders blockquotes and tables', (tester) async {
    await _pump(
      tester,
      '> 保存前请先备份项目。\n\n| 平台 | 包名 |\n| --- | --- |\n'
      '| Linux | app.deb |\n',
    );
    expect(find.textContaining('保存前请先备份项目'), findsOneWidget);
    expect(find.text('平台'), findsOneWidget);
    expect(find.text('Linux'), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(find.textContaining('|'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows images as alt text instead of loading them', (
    tester,
  ) async {
    await _pump(tester, '![更新截图](https://example.invalid/shot.png)\n');
    expect(find.text('[图片：更新截图]'), findsOneWidget);
    // Nothing may resolve a remote image during a release prompt.
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders links as styled text without a launcher', (
    tester,
  ) async {
    await _pump(tester, '详见 [Release 页面](https://example.invalid/notes)。\n');
    expect(find.textContaining('Release 页面'), findsOneWidget);
    expect(find.textContaining('example.invalid'), findsNothing);
    await tester.tap(find.textContaining('Release 页面'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders in dark mode without exceptions', (tester) async {
    await _pump(
      tester,
      '## 更新内容\n\n- 新增 `code`\n\n> 引用\n',
      brightness: Brightness.dark,
    );
    expect(find.text('更新内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
