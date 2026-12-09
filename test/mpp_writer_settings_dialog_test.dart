import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/services/mpp_writer_settings.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/mpp_writer_settings_dialog.dart';

const _initial = MppWriterConfiguration(
  jarPath: '/local/original.jar',
  licensePath: '/local/original.lic',
);
const _jar = '/local/SDK.JaR';
const _license = '/local/许可证.LIC';
const _missing = '/local/no-longer-there.lic';
const _save = '保存';
const _cancel = '取消';
const _clear = '清除配置';
const _chooseJar = '选择 JAR 文件';
const _chooseLicense = '选择许可证文件';

Future<String> _valid(String path, MppWriterFile _) async => path;

Future<void> _open(
  WidgetTester tester, {
  MppWriterConfiguration initial = const MppWriterConfiguration(),
  required Future<void> Function(MppWriterConfiguration) onSave,
  Future<String?> Function(MppWriterFile)? pickFile,
  Future<String> Function(String, MppWriterFile) validateFile = _valid,
  VoidCallback? onClose,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: lensTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              if (pickFile == null) {
                await showMppWriterSettingsDialog(
                  context: context,
                  initial: initial,
                  onSave: onSave,
                  validateFile: validateFile,
                );
              } else {
                await showMppWriterSettingsDialog(
                  context: context,
                  initial: initial,
                  onSave: onSave,
                  pickFile: pickFile,
                  validateFile: validateFile,
                );
              }
              onClose?.call();
            },
            child: const Text('打开设置'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开设置'));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _drop(WidgetTester tester, List<Object> items) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  const codec = StandardMethodCodec();
  // This is outside the dialog card, but inside the settings route's target.
  const location = [8.0, 110.0];
  await messenger.handlePlatformMessage(
    'desktop_drop',
    codec.encodeMethodCall(const MethodCall('entered', location)),
    null,
  );
  await messenger.handlePlatformMessage(
    'desktop_drop',
    codec.encodeMethodCall(
      MethodCall('performOperation_macos', [
        for (final item in items)
          if (item is String) {'path': item} else item,
      ]),
    ),
    null,
  );
  await tester.pumpAndSettle();
}

List<String> _paths(WidgetTester tester) => tester
    .widgetList<SelectableText>(find.byType(SelectableText))
    .map((widget) => widget.data!)
    .toList();

void main() {
  testWidgets(
    'the window accepts an unordered mixed-case pair without saving',
    (tester) async {
      final saved = <MppWriterConfiguration>[];
      final checked = <(String, MppWriterFile)>[];
      await _open(
        tester,
        onSave: (configuration) async => saved.add(configuration),
        validateFile: (path, file) async {
          checked.add((path, file));
          return path;
        },
      );

      await _drop(tester, [_license, _jar]);
      expect(_paths(tester), [_jar, _license]);
      expect(checked, [
        (_license, MppWriterFile.license),
        (_jar, MppWriterFile.jar),
      ]);
      expect(saved, isEmpty);

      await _tap(tester, _save);
      expect(saved.single.jarPath, _jar);
      expect(saved.single.licensePath, _license);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('single drops accumulate; a partial draft cannot be saved', (
    tester,
  ) async {
    final saved = <MppWriterConfiguration>[];
    await _open(
      tester,
      onSave: (configuration) async => saved.add(configuration),
    );

    await _drop(tester, [_jar]);
    expect(_paths(tester), [_jar]);
    await _tap(tester, _save);
    expect(find.textContaining('请选择 JAR 文件和许可证文件'), findsOneWidget);
    expect(saved, isEmpty);

    await _drop(tester, [_license]);
    expect(_paths(tester), [_jar, _license]);
    expect(find.textContaining('请选择 JAR 文件和许可证文件'), findsNothing);
    await _tap(tester, _save);
    expect(saved.single.jarPath, _jar);
    expect(saved.single.licensePath, _license);
  });

  testWidgets('invalid drop batches never change either path', (tester) async {
    final checked = <String>[];
    const inaccessible = '许可证文件不存在或无法读取，请重新选择。';
    await _open(
      tester,
      initial: _initial,
      onSave: (_) async => fail('A drop must not save the draft.'),
      validateFile: (path, _) async {
        checked.add(path);
        if (path == _missing) {
          throw const MppWriterSettingsException(inaccessible);
        }
        return path;
      },
    );

    for (final (files, error) in <(List<Object>, String)>[
      ([_jar, '/local/other.JAR'], '请每次只拖入一个 .jar 文件。'),
      ([_jar, '/local/unknown.pdf'], '请仅拖入 .jar 或 .lic 文件。'),
      ([_jar, _license, '/local/extra.lic'], '每次最多拖入一个 .jar 文件和一个 .lic 文件。'),
      (
        [
          _jar,
          {'path': _license, 'fromPromise': true},
        ],
        '请先将临时文件保存到本地',
      ),
      (
        [
          _jar,
          {'path': _license, 'isDirectory': true},
        ],
        '而不是文件夹',
      ),
      ([], '无法取得文件路径'),
    ]) {
      await _drop(tester, files);
      expect(find.textContaining(error), findsOneWidget);
      expect(_paths(tester), [_initial.jarPath, _initial.licensePath]);
      expect(checked, isEmpty);
    }

    await _drop(tester, [_jar, _missing]);
    expect(find.text(inaccessible), findsOneWidget);
    expect(checked, [_jar, _missing]);
    expect(_paths(tester), [_initial.jarPath, _initial.licensePath]);
  });

  testWidgets('pick targets its field; cancellation leaves both paths intact', (
    tester,
  ) async {
    final picked = <MppWriterFile>[];
    final checked = <(String, MppWriterFile)>[];
    final saved = <MppWriterConfiguration>[];
    await _open(
      tester,
      initial: _initial,
      onSave: (configuration) async => saved.add(configuration),
      pickFile: (file) async {
        picked.add(file);
        return file == MppWriterFile.jar ? null : _license;
      },
      validateFile: (path, file) async {
        checked.add((path, file));
        return path;
      },
    );

    await _tap(tester, _chooseJar);
    expect(picked, [MppWriterFile.jar]);
    expect(checked, isEmpty);
    expect(_paths(tester), [_initial.jarPath, _initial.licensePath]);
    await _tap(tester, _chooseLicense);
    expect(picked, [MppWriterFile.jar, MppWriterFile.license]);
    expect(checked, [(_license, MppWriterFile.license)]);
    expect(_paths(tester), [_initial.jarPath, _license]);
    expect(saved, isEmpty);
    await _tap(tester, _save);
    expect(saved.single.jarPath, _initial.jarPath);
    expect(saved.single.licensePath, _license);
  });

  testWidgets(
    'clear only affects the draft; Cancel discards and Save commits',
    (tester) async {
      final saved = <MppWriterConfiguration>[];
      Future<void> open() => _open(
        tester,
        initial: _initial,
        onSave: (configuration) async => saved.add(configuration),
        validateFile: (_, _) async =>
            fail('Clearing must not inspect any files.'),
      );
      await open();
      await _tap(tester, _clear);
      expect(find.text('未选择'), findsNWidgets(2));
      expect(saved, isEmpty);
      await _tap(tester, _cancel);
      expect(find.byType(AlertDialog), findsNothing);
      expect(saved, isEmpty);

      await open();
      expect(_paths(tester), [_initial.jarPath, _initial.licensePath]);
      await _tap(tester, _clear);
      await _tap(tester, _save);
      expect(saved.single.isEmpty, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('pending picker ignores overlapping drops and late completion', (
    tester,
  ) async {
    final picked = Completer<String?>();
    await _open(
      tester,
      initial: _initial,
      onSave: (_) async => fail('The picker must not save.'),
      pickFile: (_) => picked.future,
      validateFile: (_, _) async => fail('No path should be checked.'),
    );
    await _tap(tester, _chooseJar);
    await _drop(tester, [_license]);
    expect(_paths(tester), [_initial.jarPath, _initial.licensePath]);
    expect(
      tester
          .widget<LensButton>(find.widgetWithText(LensButton, _save))
          .onPressed,
      isNull,
    );
    await _tap(tester, _cancel);
    picked.complete(_jar);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'pending save locks dismissal, and errors leave a retryable draft',
    (tester) async {
      final pending = Completer<void>();
      var attempts = 0;
      var closed = false;
      await _open(
        tester,
        initial: _initial,
        onClose: () => closed = true,
        onSave: (_) => ++attempts == 1 ? pending.future : Future<void>.value(),
      );
      await tester.tap(find.text(_save));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(closed, isFalse);
      expect(find.text('保存中…'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(closed, isFalse);
      expect(attempts, 1);

      pending.completeError(const MppWriterSettingsException('本地设置暂时无法保存。'));
      await tester.pumpAndSettle();
      expect(find.text('本地设置暂时无法保存。'), findsOneWidget);
      expect(_paths(tester), [_initial.jarPath, _initial.licensePath]);
      await _tap(tester, _save);
      expect(attempts, 2);
      expect(closed, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('long Unicode paths are copyable in a narrow scrolling dialog', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final longPath = '/local/${'很长的目录名_With Spaces/' * 8}计划工具.jar';
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await _open(
      tester,
      initial: MppWriterConfiguration(jarPath: longPath, licensePath: _license),
      onSave: (_) async {},
      pickFile: (_) async => null,
    );
    final path = find.text(longPath);
    await tester.ensureVisible(path);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(path) + const Offset(4, 8));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(clipboard, longPath);

    await _tap(tester, _chooseLicense);
    expect(_paths(tester), [longPath, _license]);
    expect(tester.takeException(), isNull);
    await _tap(tester, _cancel);
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
