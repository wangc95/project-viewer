import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/task_column.dart';
import 'design_system.dart';
import 'resource_filter_header.dart';

class TaskColumnHeader extends StatefulWidget {
  const TaskColumnHeader({
    super.key,
    required this.column,
    required this.width,
    this.gantt = false,
    this.filter,
    this.onFilterChanged,
    this.onWidthChanged,
    this.resources = const [],
    this.resourceFilter,
    this.onResourceFilterChanged,
  });

  final TaskColumn column;
  final double width;
  final bool gantt;
  final ColumnFilter? filter;
  final ValueChanged<ColumnFilter?>? onFilterChanged;
  final ValueChanged<double?>? onWidthChanged;
  final List<String> resources;
  final String? resourceFilter;
  final ValueChanged<String?>? onResourceFilterChanged;

  @override
  State<TaskColumnHeader> createState() => _TaskColumnHeaderState();
}

class _TaskColumnHeaderState extends State<TaskColumnHeader> {
  double _dragWidth = 0;

  String get _label =>
      widget.gantt ? widget.column.ganttLabel : widget.column.label;

  Future<void> _showFilter() async {
    final navigator = Navigator.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final route = RawDialogRoute<_ColumnSelection>(
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: '关闭${widget.column.label}筛选',
      transitionDuration: Duration.zero,
      pageBuilder: (context, animation, secondaryAnimation) => themes.wrap(
        LayoutBuilder(
          builder: (context, constraints) {
            final media = MediaQuery.of(context);
            final availableWidth =
                constraints.maxWidth - media.padding.horizontal;
            final availableHeight =
                constraints.maxHeight -
                media.padding.vertical -
                media.viewInsets.bottom;
            final popupWidth = math.min(
              360.0,
              math.max(0.0, availableWidth - 16),
            );
            final popupHeight = math.min(
              440.0,
              math.max(0.0, availableHeight - 16),
            );
            final minLeft = media.padding.left + 8;
            final minTop = media.padding.top + 8;
            final left = anchor.left.clamp(
              minLeft,
              math.max(
                minLeft,
                media.padding.left + availableWidth - popupWidth - 8,
              ),
            );
            final top = anchor.bottom.clamp(
              minTop,
              math.max(
                minTop,
                media.padding.top + availableHeight - popupHeight - 8,
              ),
            );
            return Stack(
              children: [
                Positioned(
                  left: left.toDouble(),
                  top: top.toDouble(),
                  width: popupWidth,
                  height: popupHeight,
                  child: _ColumnFilterPopup(
                    column: widget.column,
                    filter: widget.filter,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    final selection = await navigator.push(route);
    // A view rebuild must not race the route's overlay removal.
    await route.completed;
    if (mounted && selection != null) {
      widget.onFilterChanged?.call(selection.filter);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final active = widget.filter?.isActive ?? false;
    final message =
        '筛选${widget.column.label}：'
        '${active ? widget.filter!.description : '全部'}';
    final resourceValue =
        widget.resourceFilter ??
        (active && widget.column == TaskColumn.resource
            ? widget.filter!.operator == ColumnFilterOperator.empty
                  ? ''
                  : widget.filter!.text
            : null);
    final resourceCallback =
        widget.onResourceFilterChanged ??
        (widget.onFilterChanged == null
            ? null
            : (String? value) => widget.onFilterChanged!(
                value == null
                    ? null
                    : ColumnFilter(
                        operator: value.isEmpty
                            ? ColumnFilterOperator.empty
                            : ColumnFilterOperator.equals,
                        text: value,
                      ),
              ));
    return SizedBox(
      width: widget.width,
      height: 42,
      child: Stack(
        children: [
          Positioned.fill(
            right: 8,
            child: widget.column == TaskColumn.resource
                ? ResourceFilterHeader(
                    label: _label,
                    width: math.max(0.0, widget.width - 8),
                    resources: widget.resources,
                    value: resourceValue,
                    onChanged: resourceCallback,
                  )
                : Tooltip(
                    message: message,
                    child: Semantics(
                      button: true,
                      label: message,
                      child: InkWell(
                        onTap: widget.onFilterChanged == null
                            ? null
                            : _showFilter,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: active
                                        ? colors.primary
                                        : colors.text,
                                  ),
                                ),
                              ),
                              Icon(
                                active
                                    ? Icons.filter_alt
                                    : Icons.filter_alt_outlined,
                                size: 14,
                                color: active ? colors.primary : colors.muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: 8,
            child: Tooltip(
              message: '调整${widget.column.label}列宽',
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeColumn,
                child: GestureDetector(
                  key: ValueKey('resize-${widget.column.name}'),
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: widget.onWidthChanged == null
                      ? null
                      : (_) => _dragWidth = widget.width,
                  onHorizontalDragUpdate: widget.onWidthChanged == null
                      ? null
                      : (details) {
                          _dragWidth = (_dragWidth + details.delta.dx)
                              .clamp(widget.column.minWidth, 1200.0)
                              .toDouble();
                          widget.onWidthChanged!(_dragWidth);
                        },
                  onDoubleTap: widget.onWidthChanged == null
                      ? null
                      : () => widget.onWidthChanged!(null),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColumnSelection {
  const _ColumnSelection(this.filter);
  final ColumnFilter? filter;
}

class _ColumnFilterPopup extends StatefulWidget {
  const _ColumnFilterPopup({required this.column, required this.filter});

  final TaskColumn column;
  final ColumnFilter? filter;

  @override
  State<_ColumnFilterPopup> createState() => _ColumnFilterPopupState();
}

class _ColumnFilterPopupState extends State<_ColumnFilterPopup> {
  late final TextEditingController _text;
  late final TextEditingController _lower;
  late final TextEditingController _upper;
  late ColumnFilterOperator _operator;
  String? _error;

  bool get _isDate =>
      widget.column == TaskColumn.start || widget.column == TaskColumn.finish;
  bool get _isId =>
      widget.column == TaskColumn.id || widget.column == TaskColumn.predecessor;
  bool get _isProgress => widget.column == TaskColumn.progress;
  bool get _isMode => widget.column == TaskColumn.mode;
  bool get _needsValue =>
      _operator != ColumnFilterOperator.empty &&
      _operator != ColumnFilterOperator.notEmpty;

  List<ColumnFilterOperator> get _operators {
    if (_isDate) {
      return const [
        ColumnFilterOperator.range,
        ColumnFilterOperator.empty,
        ColumnFilterOperator.notEmpty,
      ];
    }
    if (_isMode) {
      return const [
        ColumnFilterOperator.equals,
        ColumnFilterOperator.empty,
        ColumnFilterOperator.notEmpty,
      ];
    }
    if (widget.column == TaskColumn.predecessor) {
      return const [
        ColumnFilterOperator.contains,
        ColumnFilterOperator.empty,
        ColumnFilterOperator.notEmpty,
      ];
    }
    return [
      ColumnFilterOperator.contains,
      ColumnFilterOperator.equals,
      ColumnFilterOperator.empty,
      ColumnFilterOperator.notEmpty,
      if (widget.column == TaskColumn.id || _isProgress)
        ColumnFilterOperator.range,
    ];
  }

  @override
  void initState() {
    super.initState();
    _operator = _operators.contains(widget.filter?.operator)
        ? widget.filter!.operator
        : _operators.first;
    _text = TextEditingController(text: widget.filter?.text ?? '');
    _lower = TextEditingController(text: widget.filter?.lower ?? '');
    _upper = TextEditingController(text: widget.filter?.upper ?? '');
    if (_isMode && _text.text.isEmpty) _text.text = '普通任务';
  }

  @override
  void dispose() {
    _text.dispose();
    _lower.dispose();
    _upper.dispose();
    super.dispose();
  }

  String _operatorLabel(ColumnFilterOperator operator) => switch (operator) {
    ColumnFilterOperator.contains => '包含',
    ColumnFilterOperator.equals => '等于',
    ColumnFilterOperator.empty => '为空',
    ColumnFilterOperator.notEmpty => '非空',
    ColumnFilterOperator.range => '范围',
  };

  DateTime? _date(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
    final date = DateTime.tryParse(value);
    if (date == null || date.year < 1) return null;
    final parts = value.split('-').map(int.parse).toList();
    return date.year == parts[0] &&
            date.month == parts[1] &&
            date.day == parts[2]
        ? date
        : null;
  }

  Future<void> _pickDateRange() async {
    final lower = _date(_lower.text.trim());
    final upper = _date(_upper.text.trim());
    final start = lower ?? upper;
    final end = upper ?? lower;
    final initialRange = start == null || end == null
        ? null
        : DateTimeRange(
            start: start.isAfter(end) ? end : start,
            end: start.isAfter(end) ? start : end,
          );
    FocusScope.of(context).unfocus();
    final range = await showDateRangePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      initialDateRange: initialRange,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
      helpText: '选择日期范围',
      cancelText: '取消',
      confirmText: '确定',
      saveText: '确定',
      fieldStartLabelText: '起始日期',
      fieldEndLabelText: '结束日期',
      errorFormatText: '请输入有效日期。',
      errorInvalidText: '请输入有效日期。',
      errorInvalidRangeText: '起始日期不能晚于结束日期。',
      barrierLabel: '关闭日期范围选择',
      builder: (context, child) => SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
            child: child,
          ),
        ),
      ),
    );
    if (!mounted || range == null) return;
    setState(() {
      _lower.text = columnDate(range.start);
      _upper.text = columnDate(range.end);
      _error = null;
    });
  }

  num? _number(String value) {
    if (_isId) {
      if (!RegExp(r'^\d+$').hasMatch(value)) return null;
      return int.tryParse(value);
    }
    final number = num.tryParse(value);
    return number != null && number.isFinite ? number : null;
  }

  String? _validate(String text, String lower, String upper) {
    if (!_needsValue) return null;
    if (_operator == ColumnFilterOperator.range) {
      if (lower.isEmpty && upper.isEmpty) return '请至少输入一个范围边界。';
      if (_isDate) {
        final start = lower.isEmpty ? null : _date(lower);
        final finish = upper.isEmpty ? null : _date(upper);
        if ((lower.isNotEmpty && start == null) ||
            (upper.isNotEmpty && finish == null)) {
          return '请输入有效日期，格式为 YYYY-MM-DD。';
        }
        if (start != null && finish != null && start.isAfter(finish)) {
          return '范围起始日期不能晚于结束日期。';
        }
      } else {
        final start = lower.isEmpty ? null : _number(lower);
        final finish = upper.isEmpty ? null : _number(upper);
        if ((lower.isNotEmpty && start == null) ||
            (upper.isNotEmpty && finish == null)) {
          return _isId ? '请输入有效的非负整数 ID。' : '请输入有效数字。';
        }
        if (_isProgress &&
            ((start != null && (start < 0 || start > 100)) ||
                (finish != null && (finish < 0 || finish > 100)))) {
          return '完成百分比必须在 0 到 100 之间。';
        }
        if (start != null && finish != null && start > finish) {
          return '范围下限不能大于上限。';
        }
      }
      return null;
    }
    if (text.isEmpty) return '请输入筛选值，或选择“为空”。';
    if (_isId && _number(text) == null) return '请输入有效的非负整数 ID。';
    if (_isProgress) {
      final number = _number(text);
      if (number == null) return '请输入有效数字。';
      if (number < 0 || number > 100) return '完成百分比必须在 0 到 100 之间。';
    }
    if (_isMode && !const ['普通任务', '里程碑', '汇总任务'].contains(text)) {
      return '请选择任务模式。';
    }
    return null;
  }

  void _apply() {
    final text = _text.text.trim();
    final lower = _lower.text.trim();
    final upper = _upper.text.trim();
    final error = _validate(text, lower, upper);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(
      context,
      _ColumnSelection(
        ColumnFilter(
          operator: _operator,
          text: _needsValue && _operator != ColumnFilterOperator.range
              ? text
              : '',
          lower: _operator == ColumnFilterOperator.range ? lower : '',
          upper: _operator == ColumnFilterOperator.range ? upper : '',
        ),
      ),
    );
  }

  Widget _input(TextEditingController controller, String label, String hint) {
    return TextField(
      key: ValueKey(
        identical(controller, _lower)
            ? 'filter-lower'
            : identical(controller, _upper)
            ? 'filter-upper'
            : 'filter-text',
      ),
      controller: controller,
      autofocus: identical(controller, _text) || identical(controller, _lower),
      style: const TextStyle(fontSize: 12),
      keyboardType: _isId || _isProgress
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : TextInputType.text,
      decoration: InputDecoration(labelText: label, hintText: hint),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: (_) => _apply(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final rangeHint = _isDate
        ? 'YYYY-MM-DD'
        : _isProgress
        ? '0 到 100'
        : '任务 ID';
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              Navigator.pop(context);
              return null;
            },
          ),
        },
        child: Material(
          color: colors.surface,
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Tooltip(
                        message: '筛选${widget.column.label}',
                        child: Text(
                          '筛选${widget.column.label}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭${widget.column.label}筛选',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final operator in _operators)
                            ChoiceChip(
                              label: Text(_operatorLabel(operator)),
                              selected: _operator == operator,
                              onSelected: (_) => setState(() {
                                _operator = operator;
                                _error = null;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_needsValue)
                        if (_operator == ColumnFilterOperator.range) ...[
                          if (_isDate) ...[
                            LensButton(
                              '选择日期范围',
                              icon: Icons.date_range_rounded,
                              onPressed: _pickDateRange,
                            ),
                            const SizedBox(height: 12),
                          ],
                          _input(_lower, _isDate ? '起始日期' : '下限', rangeHint),
                          const SizedBox(height: 12),
                          _input(_upper, _isDate ? '结束日期' : '上限', rangeHint),
                          const SizedBox(height: 8),
                          Text(
                            '边界包含在范围内；留空表示不限。',
                            style: TextStyle(fontSize: 11, color: colors.muted),
                          ),
                        ] else if (_isMode)
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final mode in const ['普通任务', '里程碑', '汇总任务'])
                                ChoiceChip(
                                  label: Text(mode),
                                  selected: _text.text == mode,
                                  onSelected: (_) => setState(() {
                                    _text.text = mode;
                                    _error = null;
                                  }),
                                ),
                            ],
                          )
                        else
                          _input(
                            _text,
                            '筛选值',
                            widget.column == TaskColumn.predecessor
                                ? '指定前置任务 ID'
                                : widget.column == TaskColumn.duration
                                ? '按显示值筛选，例如 5 天、2 周'
                                : _isProgress
                                ? '完成百分比，0 到 100'
                                : _isId
                                ? '任务 ID'
                                : '输入${widget.column.label}',
                          ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            style: TextStyle(fontSize: 12, color: colors.red),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    LensButton(
                      '清除筛选',
                      onPressed: () =>
                          Navigator.pop(context, const _ColumnSelection(null)),
                    ),
                    LensButton('取消', onPressed: () => Navigator.pop(context)),
                    LensButton('应用', primary: true, onPressed: _apply),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
