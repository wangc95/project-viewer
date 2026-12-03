import 'package:material_ui/material_ui.dart';

abstract final class LensColors {
  static const primary = Color(0xFF4F46E5);
  static const ink = Color(0xFF1B2135);
  static const text = Color(0xFF5B6478);
  static const muted = Color(0xFF8A92A6);
  static const border = Color(0xFFE8EAF2);
  static const background = Color(0xFFF5F6FA);
  static const lavender = Color(0xFFEEF0FF);
  static const green = Color(0xFF16A34A);
  static const red = Color(0xFFDC2626);
  static const teal = Color(0xFF0D9488);
  static const amber = Color(0xFFB45309);
}

ThemeData lensTheme({bool includeProjectFonts = true}) => ThemeData(
  useMaterial3: true,
  fontFamily: 'ProjectViewerUI',
  fontFamilyFallback: includeProjectFonts ? const ['NotoSansSC'] : const [],
  scaffoldBackgroundColor: LensColors.background,
  dialogTheme: const DialogThemeData(
    backgroundColor: LensColors.background,
    surfaceTintColor: Colors.transparent,
  ),
  drawerTheme: const DrawerThemeData(
    backgroundColor: LensColors.background,
    surfaceTintColor: Colors.transparent,
  ),
  colorScheme: ColorScheme.fromSeed(
    seedColor: LensColors.primary,
    primary: LensColors.primary,
    surface: Colors.white,
  ),
  textTheme: const TextTheme(
    bodyMedium: TextStyle(fontSize: 13, color: LensColors.ink),
    bodySmall: TextStyle(fontSize: 11, color: LensColors.muted),
  ),
  dividerColor: LensColors.border,
  tooltipTheme: const TooltipThemeData(
    waitDuration: Duration(milliseconds: 450),
  ),
  scrollbarTheme: ScrollbarThemeData(
    thumbColor: WidgetStateProperty.all(const Color(0xFFC9CEE0)),
    thickness: WidgetStateProperty.all(6),
  ),
  inputDecorationTheme: InputDecorationTheme(
    isDense: true,
    filled: true,
    fillColor: LensColors.background,
    hintStyle: const TextStyle(fontSize: 12, color: LensColors.muted),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: LensColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: LensColors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: LensColors.primary),
    ),
  ),
);

class LensButton extends StatelessWidget {
  const LensButton(
    this.label, {
    super.key,
    this.icon,
    this.onPressed,
    this.primary = false,
    this.quiet = false,
    this.color,
    this.height = 32,
  });
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary, quiet;
  final Color? color;
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: primary ? Colors.white : color ?? LensColors.text,
        backgroundColor: primary ? LensColors.primary : Colors.transparent,
        disabledForegroundColor: LensColors.muted.withValues(alpha: .45),
        padding: EdgeInsets.symmetric(horizontal: label.isEmpty ? 8 : 12),
        minimumSize: Size(label.isEmpty ? 32 : 40, height),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: primary || quiet
              ? BorderSide.none
              : const BorderSide(color: LensColors.border),
        ),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 16),
          if (icon != null && label.isNotEmpty) const SizedBox(width: 6),
          if (label.isNotEmpty) Text(label),
        ],
      ),
    ),
  );
}

class LensBadge extends StatelessWidget {
  const LensBadge(
    this.text, {
    super.key,
    this.color = LensColors.primary,
    this.background = LensColors.lavender,
  });
  final String text;
  final Color color, background;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w600),
    ),
  );
}

class Brand extends StatelessWidget {
  const Brand({
    super.key,
    this.subtitle = false,
    this.compact = false,
    this.onTap,
  });
  final bool subtitle, compact;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: subtitle ? 36 : 32,
          height: subtitle ? 36 : 32,
          decoration: BoxDecoration(
            color: LensColors.primary,
            borderRadius: BorderRadius.circular(9),
          ),
          child: const Icon(
            Icons.stacked_bar_chart_rounded,
            color: Colors.white,
            size: 23,
          ),
        ),
        if (!compact) const SizedBox(width: 10),
        if (!compact)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ProjectViewer',
                style: TextStyle(
                  fontSize: subtitle ? 15 : 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle)
                const Text(
                  'Microsoft Project 文件查看器',
                  style: TextStyle(fontSize: 10, color: LensColors.muted),
                ),
            ],
          ),
      ],
    ),
  );
}

class LensCard extends StatelessWidget {
  const LensCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: LensColors.border),
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );
}

class ProgressTrack extends StatelessWidget {
  const ProgressTrack(
    this.value, {
    super.key,
    this.color = LensColors.primary,
    this.height = 6,
  });
  final int value;
  final Color color;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: LinearProgressIndicator(
      value: value / 100,
      minHeight: height,
      backgroundColor: const Color(0xFFEEF0F6),
      color: color,
    ),
  );
}

class SearchBox extends StatelessWidget {
  const SearchBox({
    super.key,
    required this.hint,
    required this.onChanged,
    this.width = 240,
    this.controller,
  });
  final String hint;
  final ValueChanged<String> onChanged;
  final double width;
  final TextEditingController? controller;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: 34,
    child: TextField(
      controller: controller,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 12),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 17,
          color: LensColors.muted,
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 34),
      ),
    ),
  );
}

class HorizontalBar extends StatelessWidget {
  const HorizontalBar({
    super.key,
    required this.children,
    this.height = 52,
    this.padding = 20,
  });
  final List<Widget> children;
  final double height, padding;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    height: height,
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(bottom: BorderSide(color: LensColors.border)),
    ),
    padding: EdgeInsets.symmetric(horizontal: padding),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: children),
    ),
  );
}

void showInformation(BuildContext context, String title, String message) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 400,
        child: Text(
          message,
          style: const TextStyle(
            fontSize: 13,
            height: 1.9,
            fontFamily: 'NotoSansSC',
          ),
        ),
      ),
      actions: [
        LensButton(
          '知道了',
          primary: true,
          onPressed: () => Navigator.pop(context),
        ),
      ],
    ),
  );
}

class DashedBorder extends CustomPainter {
  const DashedBorder({this.color = const Color(0xFFC9CFE3)});
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(16)),
      );
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    for (final metric in path.computeMetrics()) {
      for (double distance = 0; distance < metric.length; distance += 10) {
        canvas.drawPath(metric.extractPath(distance, distance + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder oldDelegate) => color != oldDelegate.color;
}
