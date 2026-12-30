import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/unsaved_changes_dialog.dart';

void main() {
  testWidgets('保存期间保持弹窗并显示按钮动画，成功后返回保存结果', (tester) async {
    final completer = Completer<String?>();
    var saves = 0;
    final holder = _ResultHolder();
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                holder.value = await showUnsavedChangesDialog(
                  context: context,
                  name: '计划.mpp',
                  onSave: () async {
                    saves++;
                    return completer.future;
                  },
                );
              },
              child: const Text('打开确认框'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开确认框'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(saves, 1);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('保存中…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(holder.value, isNull);

    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);

    completer.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(holder.value?.choice, UnsavedChangesChoice.save);
    expect(holder.value?.error, isNull);
  });

  testWidgets('保存失败时返回错误而不是关闭文档', (tester) async {
    final holder = _ResultHolder();
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                holder.value = await showUnsavedChangesDialog(
                  context: context,
                  name: '计划.mpp',
                  onSave: () async => '原文件已在外部修改，未覆盖。',
                );
              },
              child: const Text('打开确认框'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开确认框'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(holder.value?.choice, UnsavedChangesChoice.save);
    expect(holder.value?.error, '原文件已在外部修改，未覆盖。');
  });

  testWidgets('不保存和取消立即返回对应选择', (tester) async {
    final holder = _ResultHolder();
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                holder.value = await showUnsavedChangesDialog(
                  context: context,
                  name: '计划.mpp',
                  onSave: () async => null,
                );
              },
              child: const Text('打开确认框'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开确认框'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不保存'));
    await tester.pumpAndSettle();
    expect(holder.value?.choice, UnsavedChangesChoice.discard);

    await tester.tap(find.text('打开确认框'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(holder.value?.choice, UnsavedChangesChoice.cancel);
  });
}

class _ResultHolder {
  UnsavedChangesResult? value;
}
