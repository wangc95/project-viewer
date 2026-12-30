import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:project_viewer/main.dart';
import 'package:project_viewer/screens/welcome_screen.dart';
import 'package:project_viewer/screens/workspace_screen.dart';
import 'package:project_viewer/widgets/design_system.dart';
import 'package:project_viewer/widgets/theme_toggle_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_updates.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('theme cycles across pages and follows system brightness', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1018);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();

    void expectTheme(ThemeMode mode, Brightness brightness, IconData icon) {
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        mode,
      );
      expect(
        tester.widget<ThemeToggleButton>(find.byType(ThemeToggleButton)).mode,
        mode,
      );
      expect(find.byIcon(icon), findsOneWidget);
      final page = find.byType(WelcomeScreen).evaluate().isNotEmpty
          ? find.byType(WelcomeScreen)
          : find.byType(WorkspaceScreen);
      final context = tester.element(page);
      expect(Theme.of(context).brightness, brightness);
      expect(LensColors.of(context).surface, LensPalette(brightness).surface);
    }

    Future<void> cycle() async {
      await tester.tap(find.byType(ThemeToggleButton));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    expectTheme(
      ThemeMode.system,
      Brightness.light,
      Icons.brightness_auto_outlined,
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expectTheme(
      ThemeMode.system,
      Brightness.dark,
      Icons.brightness_auto_outlined,
    );

    await cycle();
    expectTheme(ThemeMode.light, Brightness.light, Icons.light_mode_outlined);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    await cycle();
    expectTheme(ThemeMode.dark, Brightness.dark, Icons.dark_mode_outlined);

    await tester.tap(find.text('查看示例项目'));
    await tester.pumpAndSettle();
    expectTheme(ThemeMode.dark, Brightness.dark, Icons.dark_mode_outlined);
    await tester.tap(find.text('任务表'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await cycle();
    expectTheme(
      ThemeMode.system,
      Brightness.light,
      Icons.brightness_auto_outlined,
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expectTheme(
      ThemeMode.system,
      Brightness.dark,
      Icons.brightness_auto_outlined,
    );

    await tester.tap(find.byTooltip('返回欢迎页'));
    await tester.pumpAndSettle();
    expectTheme(
      ThemeMode.system,
      Brightness.dark,
      Icons.brightness_auto_outlined,
    );
    await cycle();
    expectTheme(ThemeMode.light, Brightness.light, Icons.light_mode_outlined);
  });

  testWidgets('theme choice persists after closing and reopening the app', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1018);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    await tester.tap(find.byType(ThemeToggleButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ThemeToggleButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('theme_mode_v1'), 'dark');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      ProjectViewerApp(updateController: createTestUpdateController()),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    expect(
      tester.widget<ThemeToggleButton>(find.byType(ThemeToggleButton)).mode,
      ThemeMode.dark,
    );
  });
}
