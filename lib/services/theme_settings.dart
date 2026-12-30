import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Persists the user's light / dark / system theme choice.
abstract final class ThemeSettings {
  static const _key = 'theme_mode_v1';

  static Future<ThemeMode> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return switch (preferences.getString(_key)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.system,
      };
    } catch (_) {
      return ThemeMode.system;
    }
  }

  static Future<void> save(ThemeMode mode) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_key, switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      });
    } catch (_) {
      // Theme preference is optional; UI changes still apply for this session.
    }
  }
}
