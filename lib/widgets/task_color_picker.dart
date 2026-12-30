import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mpp_task_change.dart';
import '../models/project.dart';
import 'design_system.dart';

final _hexColorPattern = RegExp(r'^#?([0-9A-Fa-f]{6})$');

/// Parses a `#RRGGBB` string into a Flutter [Color], or null if unset/invalid.
Color? parseTaskColor(String? value) {
  final normalized = normalizeTaskColor(value);
  if (normalized == null) return null;
  final rgb = int.tryParse(normalized.substring(1), radix: 16);
  return rgb == null ? null : Color(0xFF000000 | rgb);
}

/// Normalizes a `#RRGGBB` or `RRGGBB` string to uppercase `#RRGGBB`, or null.
String? normalizeTaskColor(String? value) {
  if (value == null) return null;
  final match = _hexColorPattern.firstMatch(value.trim());
  if (match == null) return null;
  return '#${match.group(1)!.toUpperCase()}';
}

/// Formats an opaque [Color] to uppercase `#RRGGBB`.
String formatTaskColor(Color color) {
  int channel(double value) => (value * 255).round().clamp(0, 255);
  final r = channel(color.r).toRadixString(16).padLeft(2, '0');
  final g = channel(color.g).toRadixString(16).padLeft(2, '0');
  final b = channel(color.b).toRadixString(16).padLeft(2, '0');
  return '#${r.toUpperCase()}${g.toUpperCase()}${b.toUpperCase()}';
}

enum TaskColorKind { font, background }

const taskFontColorPresets = <(String, String)>[
  ('#C00000', '深红'),
  ('#DC2626', '红色'),
  ('#EA580C', '橙色'),
  ('#B45309', '琥珀'),
  ('#15803D', '绿色'),
  ('#0F766E', '青色'),
  ('#1D4ED8', '蓝色'),
  ('#4338CA', '靛蓝'),
  ('#7E22CE', '紫色'),
  ('#475569', '灰蓝'),
  ('#111827', '深黑'),
];

const taskBackgroundColorPresets = <(String, String)>[
  ('#FEE2E2', '浅红'),
  ('#FFEDD5', '浅橙'),
  ('#FEF3C7', '浅黄'),
  ('#FEF08A', '明黄'),
  ('#DCFCE7', '浅绿'),
  ('#CCFBF1', '浅青'),
  ('#DBEAFE', '浅蓝'),
  ('#E0E7FF', '浅靛'),
  ('#F3E8FF', '浅紫'),
  ('#FCE7F3', '浅粉'),
  ('#F1F5F9', '浅灰'),
];

/// Persists custom colors picked from the palette so they appear in the
/// quick-select area for subsequent edits.
abstract final class TaskColorPaletteStore {
  static const _fontKey = 'task_custom_font_colors_v1';
  static const _bgKey = 'task_custom_background_colors_v1';
  static const _maxCustomColors = 12;

  static final ValueNotifier<List<String>> _fontColors = ValueNotifier(
    const <String>[],
  );
  static final ValueNotifier<List<String>> _backgroundColors = ValueNotifier(
    const <String>[],
  );
  static bool _loaded = false;

  static ValueNotifier<List<String>> notifier(TaskColorKind kind) =>
      switch (kind) {
        TaskColorKind.font => _fontColors,
        TaskColorKind.background => _backgroundColors,
      };

  static String _key(TaskColorKind kind) => switch (kind) {
    TaskColorKind.font => _fontKey,
    TaskColorKind.background => _bgKey,
  };

  static Set<String> _presetHexes(TaskColorKind kind) => switch (kind) {
    TaskColorKind.font => {for (final (hex, _) in taskFontColorPresets) hex},
    TaskColorKind.background => {
      for (final (hex, _) in taskBackgroundColorPresets) hex,
    },
  };

  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final kind in TaskColorKind.values) {
        final stored = prefs.getStringList(_key(kind));
        if (stored == null) continue;
        final presets = _presetHexes(kind);
        final list = <String>[];
        for (final raw in stored) {
          final normalized = normalizeTaskColor(raw);
          if (normalized != null &&
              !presets.contains(normalized) &&
              !list.contains(normalized)) {
            list.add(normalized);
            if (list.length >= _maxCustomColors) break;
          }
        }
        // Preserve any custom colors added before async load completed.
        final current = notifier(kind).value;
        final merged = <String>[
          ...current,
          for (final hex in list)
            if (!current.contains(hex)) hex,
        ].take(_maxCustomColors).toList(growable: false);
        notifier(kind).value = List<String>.unmodifiable(merged);
      }
    } catch (_) {
      // Custom color persistence is best-effort; in-memory list still works.
    }
  }

  static Future<void> addCustomColor(TaskColorKind kind, String hex) async {
    final normalized = normalizeTaskColor(hex);
    if (normalized == null || _presetHexes(kind).contains(normalized)) return;
    final target = notifier(kind);
    final next = <String>[
      normalized,
      for (final item in target.value)
        if (item != normalized) item,
    ].take(_maxCustomColors).toList(growable: false);
    target.value = List<String>.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key(kind), next);
    } catch (_) {
      // Best-effort persistence.
    }
  }

  @visibleForTesting
  static void reset() {
    _loaded = false;
    _fontColors.value = const <String>[];
    _backgroundColors.value = const <String>[];
  }
}

/// Inline color selector field for task font color or background color.
class TaskColorField extends StatefulWidget {
  const TaskColorField({
    super.key,
    required this.label,
    required this.value,
    required this.presets,
    required this.onChanged,
    this.kind = TaskColorKind.font,
    this.enabled = true,
  });

  final String label;
  final String? value;
  final List<(String, String)> presets;
  final ValueChanged<String?> onChanged;
  final TaskColorKind kind;
  final bool enabled;

  @override
  State<TaskColorField> createState() => _TaskColorFieldState();
}

class _TaskColorFieldState extends State<TaskColorField> {
  late final TextEditingController _hexController;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    _hexController = TextEditingController(text: widget.value ?? '');
    unawaited(TaskColorPaletteStore.ensureLoaded());
  }

  @override
  void didUpdateWidget(covariant TaskColorField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      final next = widget.value ?? '';
      if (_hexController.text.trim().toUpperCase() != next) {
        _hexController.text = next;
      }
      _hexError = null;
    }
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _select(String? hex) {
    if (!widget.enabled) return;
    setState(() => _hexError = null);
    widget.onChanged(hex);
  }

  void _onHexChanged(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      setState(() => _hexError = null);
      widget.onChanged(null);
      return;
    }
    final normalized = normalizeTaskColor(trimmed);
    if (normalized == null) {
      setState(() => _hexError = '请输入 6 位十六进制颜色，如 #DC2626');
      return;
    }
    setState(() => _hexError = null);
    widget.onChanged(normalized);
  }

  Future<void> _openPalette() async {
    if (!widget.enabled) return;
    final initial =
        parseTaskColor(widget.value) ??
        (widget.kind == TaskColorKind.font
            ? const Color(0xFFDC2626)
            : const Color(0xFFFEF3C7));
    final picked = await showCustomColorPaletteDialog(
      context: context,
      title: '自定义${widget.label}',
      initialColor: initial,
    );
    if (!mounted || picked == null) return;
    final hex = formatTaskColor(picked);
    await TaskColorPaletteStore.addCustomColor(widget.kind, hex);
    if (!mounted) return;
    _select(hex);
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final selected = normalizeTaskColor(widget.value);
    final preview = parseTaskColor(selected);
    final presetHexes = {for (final (hex, _) in widget.presets) hex};
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: colors.text,
                ),
              ),
              const SizedBox(width: 8),
              TaskColorSwatch(color: preview, size: 16),
              const SizedBox(width: 6),
              Text(
                selected ?? '默认',
                style: TextStyle(
                  fontSize: 11,
                  color: selected == null ? colors.muted : colors.ink,
                ),
              ),
              const Spacer(),
              if (selected != null)
                TextButton(
                  onPressed: widget.enabled ? () => _select(null) : null,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 24),
                    foregroundColor: colors.primary,
                  ),
                  child: const Text('恢复默认', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          ValueListenableBuilder<List<String>>(
            valueListenable: TaskColorPaletteStore.notifier(widget.kind),
            builder: (context, customColors, _) => Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _SwatchButton(
                  tooltip: '默认（清除${widget.label}）',
                  color: null,
                  selected: selected == null,
                  enabled: widget.enabled,
                  onTap: () => _select(null),
                ),
                for (final (hex, name) in widget.presets)
                  _SwatchButton(
                    tooltip: '$name ($hex)',
                    color: parseTaskColor(hex),
                    selected: selected == hex,
                    enabled: widget.enabled,
                    onTap: () => _select(hex),
                  ),
                for (final hex in customColors)
                  if (!presetHexes.contains(hex))
                    _SwatchButton(
                      tooltip: '自定义 ($hex)',
                      color: parseTaskColor(hex),
                      selected: selected == hex,
                      enabled: widget.enabled,
                      onTap: () => _select(hex),
                    ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 132,
                child: TextField(
                  controller: _hexController,
                  enabled: widget.enabled,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '#RRGGBB',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    errorText: _hexError,
                    errorMaxLines: 2,
                  ),
                  onChanged: _onHexChanged,
                ),
              ),
              Tooltip(
                message: '打开自定义调色盘选择${widget.label}',
                child: LensButton(
                  '调色盘',
                  icon: Icons.colorize_rounded,
                  height: 34,
                  onPressed: widget.enabled ? _openPalette : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Interactive HSV color palette dialog for picking any custom RGB color.
Future<Color?> showCustomColorPaletteDialog({
  required BuildContext context,
  required String title,
  required Color initialColor,
}) => showDialog<Color>(
  context: context,
  barrierLabel: '关闭调色盘',
  builder: (context) =>
      _CustomColorPaletteDialog(title: title, initialColor: initialColor),
);

class _CustomColorPaletteDialog extends StatefulWidget {
  const _CustomColorPaletteDialog({
    required this.title,
    required this.initialColor,
  });

  final String title;
  final Color initialColor;

  @override
  State<_CustomColorPaletteDialog> createState() =>
      _CustomColorPaletteDialogState();
}

class _CustomColorPaletteDialogState extends State<_CustomColorPaletteDialog> {
  late HSVColor _hsv;
  late final TextEditingController _hexController;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor.withValues(alpha: 1));
    _hexController = TextEditingController(text: formatTaskColor(_hsv.toColor()));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _updateHsv(HSVColor next) {
    final hex = formatTaskColor(next.toColor());
    setState(() {
      _hsv = next;
      _hexError = null;
      if (_hexController.text.trim().toUpperCase() != hex) {
        _hexController.text = hex;
      }
    });
  }

  void _onHexChanged(String text) {
    final parsed = parseTaskColor(text);
    if (parsed == null) {
      setState(() => _hexError = '请输入 6 位十六进制颜色，如 #3B82F6');
      return;
    }
    setState(() {
      _hsv = HSVColor.fromColor(parsed);
      _hexError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final current = _hsv.toColor();
    final hex = formatTaskColor(current);
    final r = (current.r * 255).round();
    final g = (current.g * 255).round();
    final b = (current.b * 255).round();
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            _SaturationValueBox(
              key: const ValueKey('palette-sv-box'),
              hsv: _hsv,
              onChanged: _updateHsv,
            ),
            _HueSliderBar(
              key: const ValueKey('palette-hue-bar'),
              hue: _hsv.hue,
              onChanged: (hue) => _updateHsv(_hsv.withHue(hue)),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 36,
                  decoration: BoxDecoration(
                    color: current,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colors.ink.withValues(alpha: .22),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      TextField(
                        key: const ValueKey('palette-hex-input'),
                        controller: _hexController,
                        style: const TextStyle(fontSize: 12),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '#RRGGBB',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          errorText: _hexError,
                          errorMaxLines: 2,
                        ),
                        onChanged: _onHexChanged,
                      ),
                      Text(
                        'RGB($r, $g, $b) · $hex',
                        style: TextStyle(fontSize: 11, color: colors.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        LensButton('取消', onPressed: () => Navigator.pop(context)),
        LensButton(
          '确定',
          primary: true,
          onPressed: _hexError != null ? null : () => Navigator.pop(context, current),
        ),
      ],
    );
  }
}

class _SaturationValueBox extends StatelessWidget {
  const _SaturationValueBox({
    super.key,
    required this.hsv,
    required this.onChanged,
  });

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  void _pick(BuildContext context, Offset local) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || box.size.width <= 0 || box.size.height <= 0) return;
    final s = (local.dx / box.size.width).clamp(0.0, 1.0);
    final v = (1.0 - local.dy / box.size.height).clamp(0.0, 1.0);
    onChanged(hsv.withSaturation(s).withValue(v));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onPanDown: (details) => _pick(context, details.localPosition),
    onPanUpdate: (details) => _pick(context, details.localPosition),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: double.infinity,
        height: 168,
        child: CustomPaint(painter: _SaturationValuePainter(hsv)),
      ),
    ),
  );
}

class _SaturationValuePainter extends CustomPainter {
  const _SaturationValuePainter(this.hsv);
  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hueColor = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.white, hueColor],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(rect),
    );
    final center = Offset(
      hsv.saturation * size.width,
      (1 - hsv.value) * size.height,
    );
    canvas.drawCircle(
      center,
      7,
      Paint()
        ..color = Colors.black.withValues(alpha: .45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      center,
      6,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_SaturationValuePainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

class _HueSliderBar extends StatelessWidget {
  const _HueSliderBar({
    super.key,
    required this.hue,
    required this.onChanged,
  });

  final double hue;
  final ValueChanged<double> onChanged;

  void _pick(BuildContext context, Offset local) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || box.size.width <= 0) return;
    final next = ((local.dx / box.size.width).clamp(0.0, 1.0) * 360.0) % 360.0;
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onPanDown: (details) => _pick(context, details.localPosition),
    onPanUpdate: (details) => _pick(context, details.localPosition),
    child: SizedBox(
      width: double.infinity,
      height: 20,
      child: CustomPaint(painter: _HueBarPainter(hue)),
    ),
  );
}

class _HueBarPainter extends CustomPainter {
  const _HueBarPainter(this.hue);
  final double hue;

  static const _spectrum = <Color>[
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final bar = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 4, size.width, size.height - 8),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      bar,
      Paint()
        ..shader = const LinearGradient(
          colors: _spectrum,
        ).createShader(bar.outerRect),
    );
    final x = (hue / 360.0).clamp(0.0, 1.0) * size.width;
    final center = Offset(x, size.height / 2);
    canvas.drawCircle(
      center,
      8,
      Paint()..color = HSVColor.fromAHSV(1, hue, 1, 1).toColor(),
    );
    canvas.drawCircle(
      center,
      8,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawCircle(
      center,
      9,
      Paint()
        ..color = Colors.black.withValues(alpha: .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_HueBarPainter oldDelegate) => oldDelegate.hue != hue;
}

class TaskColorSwatch extends StatelessWidget {
  const TaskColorSwatch({super.key, required this.color, this.size = 14});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = LensColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color ?? palette.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: color == null
              ? palette.border
              : palette.ink.withValues(alpha: .22),
        ),
      ),
      child: color == null
          ? CustomPaint(painter: _SlashPainter(palette.muted))
          : null,
    );
  }
}

class _SwatchButton extends StatelessWidget {
  const _SwatchButton({
    required this.tooltip,
    required this.color,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String tooltip;
  final Color? color;
  final bool selected, enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = LensColors.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            color: color ?? palette.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected
                  ? palette.primary
                  : color == null
                  ? palette.border
                  : palette.ink.withValues(alpha: .2),
              width: selected ? 2 : 1,
            ),
          ),
          child: color == null
              ? CustomPaint(painter: _SlashPainter(palette.muted))
              : selected
              ? Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: color!.computeLuminance() > 0.55
                      ? const Color(0xFF111827)
                      : Colors.white,
                )
              : null,
        ),
      ),
    );
  }
}

class _SlashPainter extends CustomPainter {
  const _SlashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    canvas.drawLine(
      Offset(size.width - 3, 3),
      Offset(3, size.height - 3),
      paint,
    );
  }

  @override
  bool shouldRepaint(_SlashPainter oldDelegate) => color != oldDelegate.color;
}

/// Quick color editor dialog triggered from the task table row action / context menu.
Future<bool?> showTaskColorDialog({
  required BuildContext context,
  required ProjectTask task,
  required String fileName,
  required Future<String?> Function(MppTaskChange) onSave,
}) => showDialog<bool>(
  context: context,
  barrierLabel: '关闭颜色设置',
  builder: (context) =>
      _TaskColorDialog(task: task, fileName: fileName, onSave: onSave),
);

class _TaskColorDialog extends StatefulWidget {
  const _TaskColorDialog({
    required this.task,
    required this.fileName,
    required this.onSave,
  });

  final ProjectTask task;
  final String fileName;
  final Future<String?> Function(MppTaskChange) onSave;

  @override
  State<_TaskColorDialog> createState() => _TaskColorDialogState();
}

class _TaskColorDialogState extends State<_TaskColorDialog> {
  late String? _fontColor = widget.task.fontColor;
  late String? _backgroundColor = widget.task.backgroundColor;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final uid = widget.task.uid;
    if (uid == null) {
      setState(() => _error = '此任务不能编辑颜色。');
      return;
    }
    final fontChange = _fontColor == widget.task.fontColor
        ? null
        : (_fontColor ?? '');
    final bgChange = _backgroundColor == widget.task.backgroundColor
        ? null
        : (_backgroundColor ?? '');
    if (fontChange == null && bgChange == null) {
      setState(() => _error = '没有需要保存的颜色更改。');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    String? error;
    try {
      error = await widget.onSave(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: uid,
          fontColor: fontChange,
          backgroundColor: bgChange,
        ),
      );
    } catch (_) {
      error = '无法保存任务颜色，请重试。';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final previewBg =
        parseTaskColor(_backgroundColor) ??
        (widget.task.summary ? colors.surfaceVariant : colors.surface);
    final previewFg = parseTaskColor(_fontColor) ?? colors.ink;
    return AlertDialog(
      scrollable: true,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          const Text(
            '设置任务颜色',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          Text(
            '${widget.task.name} · 修改将缓存到临时文件，点击顶栏“保存”后才会替换「${widget.fileName}」',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.muted),
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: previewBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.border),
              ),
              child: Text(
                widget.task.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: widget.task.summary
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: previewFg,
                ),
              ),
            ),
            TaskColorField(
              label: '字体颜色',
              kind: TaskColorKind.font,
              value: _fontColor,
              presets: taskFontColorPresets,
              enabled: !_saving,
              onChanged: (value) => setState(() {
                _fontColor = value;
                _error = null;
              }),
            ),
            TaskColorField(
              label: '背景颜色',
              kind: TaskColorKind.background,
              value: _backgroundColor,
              presets: taskBackgroundColorPresets,
              enabled: !_saving,
              onChanged: (value) => setState(() {
                _backgroundColor = value;
                _error = null;
              }),
            ),
            if (_error case final error?)
              Text(error, style: TextStyle(fontSize: 11, color: colors.red)),
          ],
        ),
      ),
      actions: [
        if (_saving)
          const Padding(
            padding: EdgeInsets.only(right: 8, bottom: 8),
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        LensButton('取消', onPressed: _saving ? null : () => Navigator.pop(context)),
        LensButton(
          _saving ? '保存中…' : '保存',
          primary: true,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}
