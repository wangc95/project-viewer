import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

class ThemeToggleButton extends StatelessWidget {
  const ThemeToggleButton({super.key, required this.mode, this.onPressed});

  final ThemeMode mode;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final (label, nextLabel, icon) = switch (mode) {
      ThemeMode.light => ('浅色', '深色', Icons.light_mode_outlined),
      ThemeMode.dark => ('深色', '跟随系统', Icons.dark_mode_outlined),
      ThemeMode.system => ('跟随系统', '浅色', Icons.brightness_auto_outlined),
    };
    return Tooltip(
      message: '主题：$label（点击切换为$nextLabel）',
      child: Semantics(
        label: '主题：$label，切换为$nextLabel',
        child: LensButton('', icon: icon, onPressed: onPressed),
      ),
    );
  }
}
