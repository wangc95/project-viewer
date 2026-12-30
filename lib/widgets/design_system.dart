import 'package:material_ui/material_ui.dart';

abstract final class LensColors {
  static LensPalette of(BuildContext context) =>
      LensPalette(Theme.of(context).brightness);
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

class LensPalette {
  const LensPalette(this.brightness);
  final Brightness brightness;
  bool get isDark => brightness == Brightness.dark;

  Color get primary => isDark ? const Color(0xFFA5A0FF) : LensColors.primary;
  Color get ink => isDark ? const Color(0xFFE8EAF4) : LensColors.ink;
  Color get text => isDark ? const Color(0xFFB8C0D4) : LensColors.text;
  Color get muted => isDark ? const Color(0xFF9AA5BC) : LensColors.muted;
  Color get border => isDark ? const Color(0xFF343C50) : LensColors.border;
  Color get background =>
      isDark ? const Color(0xFF141824) : LensColors.background;
  Color get surface => isDark ? const Color(0xFF1D2332) : Colors.white;
  Color get lavender => isDark ? const Color(0xFF333052) : LensColors.lavender;
  Color get green => isDark ? const Color(0xFF4ADE80) : LensColors.green;
  Color get red => isDark ? const Color(0xFFFB8181) : LensColors.red;
  Color get teal => isDark ? const Color(0xFF5ED6C8) : LensColors.teal;
  Color get amber => isDark ? const Color(0xFFFBBF58) : LensColors.amber;
  Color get surfaceVariant =>
      isDark ? const Color(0xFF252C3D) : const Color(0xFFF8F9FC);
  Color get rowBorder =>
      isDark ? const Color(0xFF2C3446) : const Color(0xFFF0F2F7);
  Color get criticalBackground =>
      isDark ? const Color(0xFF382631) : const Color(0xFFFEF7F7);
  Color get warningBackground =>
      isDark ? const Color(0xFF3D3221) : const Color(0xFFFEF3C7);
  Color get warningText =>
      isDark ? const Color(0xFFFCD68A) : const Color(0xFF92400E);
  Color get track => isDark ? const Color(0xFF3A4359) : const Color(0xFFEEF0F6);
}

ThemeData lensTheme({
  bool includeProjectFonts = true,
  Brightness brightness = Brightness.light,
}) {
  final colors = LensPalette(brightness);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'ProjectViewerUI',
    fontFamilyFallback: includeProjectFonts ? const ['NotoSansSC'] : const [],
    scaffoldBackgroundColor: colors.background,
    dialogTheme: DialogThemeData(
      backgroundColor: colors.background,
      surfaceTintColor: Colors.transparent,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: colors.background,
      surfaceTintColor: Colors.transparent,
    ),
    colorScheme: ColorScheme.fromSeed(
      brightness: brightness,
      seedColor: LensColors.primary,
      primary: colors.primary,
      surface: colors.surface,
    ),
    textTheme: TextTheme(
      bodyMedium: TextStyle(fontSize: 13, color: colors.ink),
      bodySmall: TextStyle(fontSize: 11, color: colors.muted),
    ),
    dividerColor: colors.border,
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 450),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(
        colors.isDark ? colors.track : const Color(0xFFC9CEE0),
      ),
      thickness: WidgetStateProperty.all(6),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: colors.background,
      hintStyle: TextStyle(fontSize: 12, color: colors.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.primary),
      ),
    ),
  );
}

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
    this.loading = false,
  });
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary, quiet, loading;
  final Color? color;
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: primary
            ? Colors.white
            : color ?? LensColors.of(context).text,
        backgroundColor: primary ? LensColors.primary : Colors.transparent,
        disabledForegroundColor: LensColors.of(context).muted
            .withValues(alpha: .45),
        padding: EdgeInsets.symmetric(horizontal: label.isEmpty ? 8 : 12),
        minimumSize: Size(label.isEmpty ? 32 : 40, height),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: primary || quiet
              ? BorderSide.none
              : BorderSide(color: LensColors.of(context).border),
        ),
        // A bare TextStyle here would replace the themed one wholesale and drop
        // the app font family, so labels fall back to the platform font.
        textStyle: (Theme.of(context).textTheme.labelLarge ?? const TextStyle())
            .copyWith(fontSize: 12, fontWeight: FontWeight.w500),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: primary
                    ? Colors.white.withValues(alpha: .9)
                    : LensColors.of(context).text,
              ),
            )
          else if (icon != null)
            Icon(icon, size: 16),
          if ((loading || icon != null) && label.isNotEmpty)
            const SizedBox(width: 6),
          if (label.isNotEmpty) Text(label),
        ],
      ),
    ),
  );
}

class LensBadge extends StatelessWidget {
  const LensBadge(this.text, {super.key, this.color, this.background});
  final String text;
  final Color? color, background;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: background ?? LensColors.of(context).lavender,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color ?? LensColors.of(context).primary,
        fontSize: 10,
        fontWeight: FontWeight.w600,
      ),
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
                Text(
                  'Microsoft Project 文件查看器',
                  style: TextStyle(
                    fontSize: 10,
                    color: LensColors.of(context).muted,
                  ),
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
      color: LensColors.of(context).surface,
      border: Border.all(color: LensColors.of(context).border),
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
      backgroundColor: LensColors.of(context).track,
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
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 17,
          color: LensColors.of(context).muted,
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
    decoration: BoxDecoration(
      color: LensColors.of(context).surface,
      border: Border(bottom: BorderSide(color: LensColors.of(context).border)),
    ),
    padding: EdgeInsets.symmetric(horizontal: padding),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: children),
    ),
  );
}

/// Input decoration for form fields inside dialogs and panels. The theme
/// fills fields with the page colour, which is invisible where the surface is
/// already that colour (dialogs), so forms ask for a contrasting surface here.
InputDecoration lensFieldDecoration(
  BuildContext context,
  String label, {
  String? hint,
  Widget? suffixIcon,
  Widget? prefixIcon,
  bool alignLabelWithHint = false,
}) {
  final colors = LensColors.of(context);
  TextStyle labelStyle(Color color, double size) =>
      TextStyle(fontSize: size, color: color, letterSpacing: .1);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: color, width: width),
      );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    suffixIcon: suffixIcon,
    prefixIcon: prefixIcon,
    alignLabelWithHint: alignLabelWithHint,
    isDense: true,
    filled: true,
    fillColor: colors.surface,
    // Always float the label so a column of fields reads as label + value
    // everywhere, rather than mixing floated labels with centred placeholders.
    floatingLabelBehavior: FloatingLabelBehavior.always,
    labelStyle: labelStyle(colors.text, 12),
    // Shrink the floated label so it clears the border instead of crowding it.
    floatingLabelStyle: labelStyle(colors.text, 11),
    hintStyle: labelStyle(colors.muted, 12),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: border(colors.border),
    enabledBorder: border(colors.border),
    disabledBorder: border(colors.border.withValues(alpha: .5)),
    focusedBorder: border(colors.primary, 1.5),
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
