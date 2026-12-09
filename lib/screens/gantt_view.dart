import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/gantt_dependencies.dart';
import '../models/project.dart';
import '../models/task_column.dart';
import '../widgets/design_system.dart';
import '../widgets/task_column_header.dart';
import '../widgets/task_name.dart';

class GanttView extends StatefulWidget {
  const GanttView({
    super.key,
    required this.project,
    required this.tasks,
    required this.collapsed,
    required this.onToggle,
    required this.onSelect,
    required this.critical,
    required this.baseline,
    required this.zoom,
    required this.selectedId,
    required this.showResources,
    this.resourceOptions = const [],
    this.resourceFilter,
    this.onResourceFilterChanged,
    this.columnWidths = const {},
    this.columnFilters = const {},
    this.onColumnFilterChanged,
    this.onColumnWidthChanged,
  });
  final Project project;
  final List<ProjectTask> tasks;
  final List<String> resourceOptions;
  final String? resourceFilter;
  final ValueChanged<String?>? onResourceFilterChanged;
  final Map<TaskColumn, double> columnWidths;
  final Map<TaskColumn, ColumnFilter> columnFilters;
  final void Function(TaskColumn, ColumnFilter?)? onColumnFilterChanged;
  final void Function(TaskColumn, double?)? onColumnWidthChanged;
  final Set<int> collapsed;
  final ValueChanged<ProjectTask> onSelect, onToggle;
  final bool critical, baseline, showResources;
  final double zoom;
  final int? selectedId;
  @override
  State<GanttView> createState() => _GanttViewState();
}

class _GanttViewState extends State<GanttView> {
  final vertical = ScrollController();
  final horizontal = ScrollController();
  final _dependencies = GanttDependencyCache();
  late final Listenable _scrollRepaint = Listenable.merge([
    vertical,
    horizontal,
  ]);
  List<ProjectTask>? _dateTasks;
  DateTime _start = DateTime(2000);
  DateTime _finish = DateTime(2000);

  void _updateDates() {
    if (identical(_dateTasks, widget.project.tasks)) return;
    _dateTasks = widget.project.tasks;
    _start = _dateTasks!.isEmpty ? DateTime(2000) : widget.project.start;
    _finish = _dateTasks!.isEmpty ? _start : widget.project.finish;
  }

  @override
  void dispose() {
    vertical.dispose();
    horizontal.dispose();
    super.dispose();
  }

  LensPalette get palette => LensColors.of(context);

  List<TaskColumn> get visibleColumns => [
    TaskColumn.id,
    TaskColumn.name,
    TaskColumn.duration,
    TaskColumn.start,
    TaskColumn.finish,
    TaskColumn.predecessor,
    if (widget.showResources) TaskColumn.resource,
  ];
  double columnWidth(TaskColumn column) {
    final width = widget.columnWidths[column];
    return width != null && width.isFinite
        ? math.max(column.minWidth, width)
        : column.defaultWidth(gantt: true);
  }

  double get tableWidth => visibleColumns.fold<double>(
    0,
    (width, column) => width + columnWidth(column),
  );
  static const rowHeight = 34.0;
  static const headerHeight = 46.0;
  double get weekWidth => 40 * widget.zoom;
  int get weeks => math.max(20, (_finish.difference(_start).inDays / 7).ceil());
  @override
  Widget build(BuildContext context) {
    _updateDates();
    final dependencyIndex = _dependencies.resolve(
      tasks: widget.tasks,
      start: _start,
      weekWidth: weekWidth,
      demo: widget.project.isDemo,
    );
    final origin = tableWidth;
    final colors = palette;
    return Container(
      color: colors.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final chartWidth = math.max(
            weeks * weekWidth,
            constraints.maxWidth - origin,
          );
          return Scrollbar(
            controller: horizontal,
            thumbVisibility: true,
            notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
            child: Scrollbar(
              controller: vertical,
              thumbVisibility: widget.tasks.isNotEmpty,
              notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
              child: Stack(
                children: [
                  SingleChildScrollView(
                    controller: horizontal,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: origin + chartWidth,
                      height: constraints.maxHeight,
                      child: Column(
                        children: [
                          SizedBox(
                            height: headerHeight,
                            child: Row(
                              children: [
                                _tableHeader(),
                                if (widget.project.tasks.isEmpty)
                                  SizedBox(width: chartWidth)
                                else
                                  _timelineHeader(chartWidth),
                              ],
                            ),
                          ),
                          Expanded(
                            child: widget.tasks.isEmpty
                                ? const SizedBox.expand()
                                : ListView.builder(
                                    key: const ValueKey('gantt-task-list'),
                                    controller: vertical,
                                    primary: false,
                                    padding: EdgeInsets.zero,
                                    itemExtent: rowHeight,
                                    scrollCacheExtent:
                                        const ScrollCacheExtent.pixels(
                                          rowHeight * 3,
                                        ),
                                    itemCount: widget.tasks.length,
                                    itemBuilder: (context, index) {
                                      final task = widget.tasks[index];
                                      return SizedBox(
                                        key: ValueKey('gantt-row-${task.id}'),
                                        height: rowHeight,
                                        child: Row(
                                          children: [
                                            _taskRow(task),
                                            _chartRow(task, chartWidth),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // This is the physical body viewport, not the horizontally
                  // scrolling, potentially many-thousand-pixel content canvas.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: headerHeight,
                    bottom: 0,
                    child: widget.tasks.isEmpty
                        ? Center(
                            child: Text(
                              widget.project.tasks.isEmpty
                                  ? '没有可显示的任务'
                                  : '没有符合筛选条件的任务',
                              style: TextStyle(color: colors.muted),
                            ),
                          )
                        : IgnorePointer(
                            child: CustomPaint(
                              key: const ValueKey('gantt-dependency-viewport'),
                              painter: DependencyPainter(
                                index: dependencyIndex,
                                vertical: vertical,
                                horizontal: horizontal,
                                repaint: _scrollRepaint,
                                chartOrigin: origin,
                                chartWidth: chartWidth,
                                highlight: widget.critical,
                                palette: colors,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _cell(
    String text,
    double width, {
    bool center = false,
    Color? color,
    bool header = false,
  }) => SizedBox(
    width: width,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: center ? 0 : 5),
      child: Text(
        text,
        textAlign: center ? TextAlign.center : TextAlign.left,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: header ? 11 : 10.5,
          color: color ?? palette.text,
          fontWeight: header ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    ),
  );

  Widget _tableHeader() => Container(
    width: tableWidth,
    height: 46,
    color: palette.surfaceVariant,
    foregroundDecoration: BoxDecoration(
      border: Border(
        right: BorderSide(color: palette.border),
        bottom: BorderSide(color: palette.border),
      ),
    ),
    child: Row(
      children: [
        for (final column in visibleColumns)
          TaskColumnHeader(
            column: column,
            width: columnWidth(column),
            gantt: true,
            filter: widget.columnFilters[column],
            onFilterChanged: (value) =>
                widget.onColumnFilterChanged?.call(column, value),
            onWidthChanged: (value) =>
                widget.onColumnWidthChanged?.call(column, value),
            resources: widget.resourceOptions,
            resourceFilter: widget.resourceFilter,
            onResourceFilterChanged: widget.onResourceFilterChanged,
          ),
      ],
    ),
  );

  Widget _taskRow(ProjectTask task) => Material(
    color: task.id == widget.selectedId
        ? palette.lavender
        : task.summary
        ? palette.surfaceVariant
        : task.critical && widget.critical
        ? palette.criticalBackground
        : palette.surface,
    child: InkWell(
      onTap: () => widget.onSelect(task),
      child: Container(
        key: ValueKey('gantt-table-${task.id}'),
        width: tableWidth,
        height: rowHeight,
        foregroundDecoration: BoxDecoration(
          border: Border(
            right: BorderSide(color: palette.border),
            bottom: BorderSide(color: palette.rowBorder),
          ),
        ),
        child: Row(
          children: [
            for (final column in visibleColumns)
              if (column == TaskColumn.name)
                SizedBox(
                  width: columnWidth(column),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 5, right: 10),
                    child: TaskName(
                      task: task,
                      collapsed: widget.collapsed.contains(task.id),
                      onToggle: () => widget.onToggle(task),
                      highlightCritical: widget.critical,
                    ),
                  ),
                )
              else
                _cell(
                  _columnValue(column, task),
                  columnWidth(column),
                  center: column == TaskColumn.id,
                  color:
                      column == TaskColumn.id || column == TaskColumn.resource
                      ? palette.muted
                      : column == TaskColumn.predecessor
                      ? palette.primary
                      : null,
                ),
          ],
        ),
      ),
    ),
  );

  String _columnValue(TaskColumn column, ProjectTask task) => switch (column) {
    TaskColumn.start => dateLabel(task.start),
    TaskColumn.finish => dateLabel(task.finish),
    TaskColumn.resource => task.resource.isEmpty ? '—' : task.resource,
    TaskColumn.predecessor =>
      column.value(task).isEmpty ? '—' : column.value(task),
    _ => column.value(task),
  };

  Widget _timelineHeader(double width) {
    final months = <(String, int)>[];
    for (var i = 0; i < weeks; i++) {
      final date = _start.add(Duration(days: i * 7));
      final label = '${date.year} 年 ${date.month} 月';
      if (months.isNotEmpty && months.last.$1 == label) {
        final last = months.removeLast();
        months.add((label, last.$2 + 1));
      } else {
        months.add((label, 1));
      }
    }
    return Container(
      width: width,
      color: palette.surfaceVariant,
      child: Column(
        children: [
          SizedBox(
            height: 23,
            child: Row(
              children: months
                  .map(
                    (month) => Container(
                      width: month.$2 * weekWidth,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(color: palette.border),
                          bottom: BorderSide(color: palette.border),
                        ),
                      ),
                      child: Text(
                        month.$1,
                        style: TextStyle(
                          fontSize: 10,
                          color: palette.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          SizedBox(
            height: 23,
            child: Row(
              children: List.generate(weeks, (i) {
                final date = _start.add(Duration(days: i * 7));
                return Container(
                  width: weekWidth,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      right: BorderSide(color: palette.border),
                      bottom: BorderSide(color: palette.border),
                    ),
                  ),
                  child: Text(
                    '${date.month}/${date.day}',
                    style: TextStyle(fontSize: 9, color: palette.muted),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chartRow(ProjectTask task, double width) {
    final left = task.start.difference(_start).inDays / 7 * weekWidth;
    final barWidth = math.max(
      8.0,
      (task.finish.difference(task.start).inDays +
              (widget.project.isDemo ? 3 : 1)) /
          7 *
          weekWidth,
    );
    final color = task.critical && widget.critical
        ? palette.red
        : task.progress == 100
        ? palette.green
        : palette.primary;
    return Container(
      key: ValueKey('gantt-chart-${task.id}'),
      width: width,
      height: rowHeight,
      decoration: BoxDecoration(
        color: task.id == widget.selectedId
            ? palette.lavender
            : task.summary
            ? palette.surfaceVariant
            : task.critical && widget.critical
            ? palette.criticalBackground
            : palette.surface,
        border: Border(bottom: BorderSide(color: palette.rowBorder)),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: GridPainter(
                weekWidth: weekWidth,
                palette: palette,
                horizontal: horizontal,
                repaint: _scrollRepaint,
                chartOrigin: tableWidth,
              ),
            ),
          ),
          if (widget.baseline &&
              !task.milestone &&
              (widget.project.isDemo || task.hasBaseline))
            Positioned(
              left: task.hasBaseline
                  ? task.baselineStart!.difference(_start).inDays /
                        7 *
                        weekWidth
                  : left,
              top: 27,
              child: Container(
                width: task.hasBaseline
                    ? math.max(
                        3.0,
                        (task.baselineFinish!
                                    .difference(task.baselineStart!)
                                    .inDays +
                                1) /
                            7 *
                            weekWidth,
                      )
                    : barWidth * .88,
                height: 3,
                decoration: BoxDecoration(
                  color: palette.isDark
                      ? palette.muted
                      : const Color(0xFFB4BCCF),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          Positioned(
            left: task.milestone ? math.max(0, left - 6) : left,
            top: task.summary ? 12 : 9,
            child: Tooltip(
              message:
                  '${task.name}\n${dateLabel(task.start)} — ${dateLabel(task.finish)}\n完成 ${task.progress}%',
              child: InkWell(
                onTap: () => widget.onSelect(task),
                child: task.milestone
                    ? Transform.rotate(
                        angle: math.pi / 4,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: palette.isDark
                                ? palette.amber
                                : const Color(0xFFF59E0B),
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      )
                    : task.summary
                    ? Container(
                        width: barWidth,
                        height: 9,
                        decoration: BoxDecoration(
                          color: palette.isDark
                              ? palette.text
                              : const Color(0xFF3E4B6B),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      )
                    : Container(
                        width: barWidth,
                        height: 15,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: .2),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: color.withValues(alpha: .3),
                            width: .5,
                          ),
                        ),
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: task.progress / 100,
                          child: Container(
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class GridPainter extends CustomPainter {
  GridPainter({
    required this.weekWidth,
    required this.palette,
    required this.horizontal,
    required Listenable repaint,
    required this.chartOrigin,
  }) : super(repaint: repaint);

  final double weekWidth, chartOrigin;
  final LensPalette palette;
  final ScrollController horizontal;

  @override
  void paint(Canvas canvas, Size size) {
    if (!horizontal.hasClients || !horizontal.position.hasContentDimensions) {
      return;
    }
    final offset = horizontal.offset;
    final viewportWidth = horizontal.position.viewportDimension;
    final left = math.max(0.0, offset - chartOrigin);
    final right = math.min(size.width, offset + viewportWidth - chartOrigin);
    if (right <= left || weekWidth <= 0) return;
    final line = Paint()
      ..color = palette.rowBorder
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(left, 0, right, size.height));
    for (
      var x = (left / weekWidth).floor() * weekWidth;
      x <= right;
      x += weekWidth
    ) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(GridPainter oldDelegate) =>
      weekWidth != oldDelegate.weekWidth ||
      chartOrigin != oldDelegate.chartOrigin ||
      palette.brightness != oldDelegate.palette.brightness ||
      horizontal != oldDelegate.horizontal;
}

class DependencyPainter extends CustomPainter {
  DependencyPainter({
    required this.index,
    required this.vertical,
    required this.horizontal,
    required Listenable repaint,
    required this.chartOrigin,
    required this.chartWidth,
    required this.highlight,
    required this.palette,
  }) : super(repaint: repaint);

  final GanttDependencyIndex index;
  final ScrollController vertical, horizontal;
  final double chartOrigin, chartWidth;
  final LensPalette palette;
  final bool highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final dx = chartOrigin - (horizontal.hasClients ? horizontal.offset : 0);
    final dy = vertical.hasClients ? vertical.offset : 0.0;
    final clip = Rect.fromLTRB(
      math.max(0, dx),
      0,
      math.min(size.width, dx + chartWidth),
      size.height,
    );
    if (clip.isEmpty) return;
    final chartViewport = clip.shift(Offset(-dx, dy));
    final normal = Paint()
      ..color = palette.isDark ? palette.muted : const Color(0xFFADB5CA)
      ..strokeWidth = .9
      ..style = PaintingStyle.stroke;
    final critical = Paint()
      ..color = palette.red.withValues(alpha: palette.isDark ? .75 : .5)
      ..strokeWidth = .9
      ..style = PaintingStyle.stroke;
    canvas.save();
    canvas.clipRect(clip);
    canvas.translate(dx, -dy);
    for (final edge in index.query(chartViewport)) {
      final paint = edge.critical && highlight ? critical : normal;
      canvas.drawPath(edge.path, paint);
      canvas.drawPath(edge.arrowPath, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(DependencyPainter oldDelegate) =>
      index != oldDelegate.index ||
      chartOrigin != oldDelegate.chartOrigin ||
      chartWidth != oldDelegate.chartWidth ||
      highlight != oldDelegate.highlight ||
      palette.brightness != oldDelegate.palette.brightness ||
      vertical != oldDelegate.vertical ||
      horizontal != oldDelegate.horizontal;
}
