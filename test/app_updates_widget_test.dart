import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/screens/welcome_screen.dart';
import 'package:project_viewer/services/app_updates.dart';
import 'package:project_viewer/widgets/design_system.dart';

import 'support/app_updates.dart';

class _FakeUpdateService implements UpdateService {
  @override
  bool supported = true;
  String version = '2.3.4+12';
  String? installResult;
  UpdateRelease? available;
  Object? checkError;
  Completer<String>? pendingVersion;
  Completer<UpdateRelease?>? pendingCheck;
  Completer<void>? pendingInstall;
  void Function(double?)? reportProgress;
  void Function()? reportInstalling;
  VoidCallback? onVersionRead;
  int versionReads = 0;
  int checks = 0;
  int installs = 0;
  bool disposed = false;

  @override
  Future<String> currentVersion() async {
    versionReads++;
    onVersionRead?.call();
    return pendingVersion == null ? version : pendingVersion!.future;
  }

  @override
  Future<UpdateRelease?> check(String currentVersion) async {
    checks++;
    if (checkError != null) throw checkError!;
    return pendingCheck == null ? available : pendingCheck!.future;
  }

  @override
  Future<void> install(
    UpdateRelease release, {
    required void Function(double?) onProgress,
    required void Function() onInstalling,
  }) async {
    installs++;
    reportProgress = onProgress;
    reportInstalling = onInstalling;
    await pendingInstall?.future;
  }

  @override
  Future<String?> takeInstallResult() async => installResult;

  @override
  void dispose() => disposed = true;
}

UpdateRelease _release({String notes = ''}) => UpdateRelease(
  version: '2.4.0',
  notes: notes,
  asset: UpdateAsset(
    name: 'update.tar.gz',
    url: Uri.https('example.invalid', '/update.tar.gz'),
    size: 100,
  ),
  checksumAsset: UpdateAsset(
    name: 'SHA256SUMS',
    url: Uri.https('example.invalid', '/SHA256SUMS'),
    size: 100,
  ),
  target: UpdateTarget.linuxPortable,
);

void main() {
  Future<UpdateController> launch(
    WidgetTester tester,
    _FakeUpdateService service, {
    Size size = const Size(1440, 1018),
    IgnoredUpdateStore? ignoredStore,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = UpdateController(
      service: service,
      ignoredStore: ignoredStore ?? MemoryIgnoredUpdateStore(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(ProjectViewerApp(updateController: controller));
    await tester.pump();
    return controller;
  }

  LensButton action(WidgetTester tester) => tester.widget<LensButton>(
    find.byKey(const ValueKey('app-update-action')),
  );

  testWidgets('standalone welcome uses supplied version without checking', (
    tester,
  ) async {
    final service = _FakeUpdateService();
    final controller = UpdateController(
      service: service,
      ignoredStore: MemoryIgnoredUpdateStore(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: Scaffold(
          body: WelcomeScreen(
            onOpenDemo: () {},
            onPick: () {},
            onDrop: (_, _) async {},
            updateController: controller,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('版本读取中…'), findsOneWidget);
    expect(service.versionReads, 0);
    expect(service.checks, 0);

    await tester.pumpWidget(
      MaterialApp(
        theme: lensTheme(),
        home: Scaffold(
          body: WelcomeScreen(
            version: '7.8.9+10',
            onOpenDemo: () {},
            onPick: () {},
            onDrop: (_, _) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('v7.8.9+10'), findsOneWidget);
    await tester.tap(find.byTooltip('关于 ProjectViewer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ProjectViewer v7.8.9+10'), findsOneWidget);
    expect(find.textContaining('v0.0.3'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup checks after first frame and shows runtime version', (
    tester,
  ) async {
    final service = _FakeUpdateService()
      ..pendingVersion = Completer<String>()
      ..pendingCheck = Completer<UpdateRelease?>();
    service.onVersionRead = () {
      expect(find.byType(WelcomeScreen), findsOneWidget);
    };
    await launch(tester, service);
    expect(find.text('版本读取中…'), findsOneWidget);
    expect(service.versionReads, 1);
    expect(action(tester).onPressed, isNull);
    service.pendingVersion!.complete(service.version);
    await tester.pump();
    await tester.pump();
    expect(find.text('v2.3.4+12'), findsOneWidget);
    expect(find.text('检查中…'), findsOneWidget);
    expect(action(tester).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    service.pendingCheck!.complete(null);
    await tester.pumpAndSettle();
    expect(service.checks, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('检查更新'), findsOneWidget);
    await tester.tap(find.byTooltip('关于 ProjectViewer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ProjectViewer v2.3.4+12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual check reports latest and prevents duplicate checks', (
    tester,
  ) async {
    final service = _FakeUpdateService();
    await launch(tester, service);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    service.pendingCheck = Completer<UpdateRelease?>();
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    expect(service.checks, 2);
    expect(action(tester).onPressed, isNull);
    service.pendingCheck!.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('当前已是最新版本。'), findsOneWidget);
    expect(service.checks, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup failure is silent and manual retry reports error', (
    tester,
  ) async {
    final service = _FakeUpdateService()
      ..checkError = const UpdateException('网络不可用，请稍后重试。');
    await launch(tester, service);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('更新失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新失败'), findsOneWidget);
    expect(find.text('网络不可用，请稍后重试。'), findsOneWidget);
    expect(service.checks, 2);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    service.checkError = null;
    service.available = _release();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    // A manual check that finds a release opens the prompt with its notes.
    expect(find.text('发现新版本 v2.4.0'), findsOneWidget);
    expect(find.text('忽略本次更新'), findsOneWidget);
    expect(find.text('下载更新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('startup prompt shows notes and ignoring silences it', (
    tester,
  ) async {
    final store = MemoryIgnoredUpdateStore();
    final service = _FakeUpdateService()
      ..available = _release(
        notes: '## 更新内容\n\n- 新增**任务编辑**\n- 修复 macOS 打包',
      );
    await launch(tester, service, ignoredStore: store);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v2.4.0'), findsOneWidget);
    expect(find.text('当前版本 v2.3.4+12'), findsOneWidget);
    // Notes render as Markdown, so the heading and list items are separate
    // widgets and the markup characters are gone.
    expect(find.text('更新内容'), findsOneWidget);
    expect(find.textContaining('新增任务编辑'), findsOneWidget);
    expect(find.textContaining('修复 macOS 打包'), findsOneWidget);
    expect(find.textContaining('##'), findsNothing);
    expect(find.textContaining('**'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('忽略本次更新'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.version, '2.4.0');

    // The next launch keeps quiet about the skipped release.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await launch(tester, service, ignoredStore: store);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('查看更新'), findsOneWidget);
    // Asking explicitly still opens the prompt.
    await tester.tap(find.text('查看更新'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 v2.4.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'download starts in the prompt and survives workspace navigation',
    (tester) async {
      final service = _FakeUpdateService()
        ..available = _release()
        ..pendingInstall = Completer<void>();
      await launch(tester, service);
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v2.4.0'), findsOneWidget);
      await tester.tap(find.text('下载更新'));
      await tester.pump();
      expect(service.installs, 1);
      final dialogDownload = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(LensButton, '下载中…'),
      );
      expect(dialogDownload, findsOneWidget);
      expect(tester.widget<LensButton>(dialogDownload).onPressed, isNull);
      service.reportProgress!(.42);
      await tester.pump();
      // One progress caption and one button label inside the prompt, plus the
      // footer that keeps downloading after the prompt is dismissed.
      expect(find.text('下载中 42%'), findsNWidgets(3));
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .42,
      );
      // Closing the prompt leaves the download running in the footer.
      await tester.tap(find.text('后台下载'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('下载中 42%'), findsOneWidget);
      await tester.tap(find.text('查看示例项目'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回欢迎页'));
      await tester.pump();
      expect(find.text('下载中 42%'), findsOneWidget);
      expect(service.checks, 1);
      expect(service.installs, 1);
      service.reportInstalling!();
      await tester.pump();
      expect(find.text('安装中…'), findsOneWidget);
      expect(action(tester).onPressed, isNull);
      service.pendingInstall!.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed installation reports in the prompt and can retry', (
    tester,
  ) async {
    final service = _FakeUpdateService()
      ..available = _release()
      ..pendingInstall = Completer<void>();
    await launch(tester, service);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载更新'));
    await tester.pump();
    service.pendingInstall!.completeError(const UpdateException('安装失败。'));
    await tester.pumpAndSettle();
    expect(find.text('安装失败。'), findsOneWidget);
    expect(find.text('重试下载'), findsOneWidget);
    service.pendingInstall = Completer<void>();
    await tester.tap(find.text('重试下载'));
    await tester.pump();
    expect(service.installs, 2);
    expect(service.checks, 2);
    service.pendingInstall!.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('unsupported platform disables update while showing version', (
    tester,
  ) async {
    final service = _FakeUpdateService()..supported = false;
    await launch(tester, service);
    await tester.pumpAndSettle();
    expect(find.text('v2.3.4+12'), findsOneWidget);
    expect(find.text('暂不支持更新'), findsOneWidget);
    expect(action(tester).onPressed, isNull);
    expect(service.checks, 0);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prior installer failure stays nonmodal on a small screen', (
    tester,
  ) async {
    final service = _FakeUpdateService()
      ..available = _release()
      ..installResult = '上次安装未完成，请重试。';
    await launch(tester, service, size: const Size(390, 844));
    await tester.pumpAndSettle();
    // A rollback note is informational: the prompt still opens, and both the
    // note and the new version stay visible without blocking the layout.
    expect(find.text('发现新版本 v2.4.0'), findsOneWidget);
    expect(find.text('忽略本次更新'), findsOneWidget);
    expect(find.text('下载更新'), findsOneWidget);
    await tester.tap(find.text('忽略本次更新'));
    await tester.pumpAndSettle();
    expect(find.text('更新提示'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending manual check can finish after home is disposed', (
    tester,
  ) async {
    final service = _FakeUpdateService();
    final controller = await launch(tester, service);
    await tester.pumpAndSettle();
    service.pendingCheck = Completer<UpdateRelease?>();
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(service.disposed, isFalse);
    service.pendingCheck!.complete(null);
    await tester.pumpAndSettle();
    expect(controller.stage, UpdateStage.idle);
    expect(tester.takeException(), isNull);
  });
}
