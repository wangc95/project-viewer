import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../widgets/design_system.dart';
import '../widgets/task_name.dart';
import '../widgets/resource_filter_header.dart';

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
  });
  final Project project;
  final List<ProjectTask> tasks;
  final List<String> resourceOptions;
  final String? resourceFilter;
  final ValueChanged<String?>? onResourceFilterChanged;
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
  @override
  void dispose() {
    vertical.dispose();
    horizontal.dispose();
    super.dispose();
  }

  LensPalette get palette => LensColors.of(context);

  double get tableWidth => widget.showResources ? 640 : 536;
  static const rowHeight = 34.0;
  double get weekWidth => 40 * widget.zoom;
  int get weeks => math.max(
    20,
    (widget.project.finish.difference(widget.project.start).inDays / 7).ceil(),
  );
  @override
  Widget build(BuildContext context) {
    return Container(
      color: palette.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final chartWidth = math.max(
            weeks * weekWidth,
            constraints.maxWidth - tableWidth,
          );
          return Scrollbar(
            controller: horizontal,
            thumbVisibility: true,
            notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
            child: SingleChildScrollView(
              controller: horizontal,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth + chartWidth,
                height: constraints.maxHeight,
                child: Column(
                  children: [
                    SizedBox(
                      height: 46,
                      child: Row(
                        children: [_tableHeader(), _timelineHeader(chartWidth)],
                      ),
                    ),
                    Expanded(
                      child: widget.tasks.isEmpty
                          ? Center(
                              child: Text(
                                '没有符合筛选条件的任务',
                                style: TextStyle(color: palette.muted),
                              ),
                            )
                          : Scrollbar(
                              controller: vertical,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                controller: vertical,
                                child: Stack(
                                  children: [
                                    Column(
                                      children: widget.tasks
                                          .map(
                                            (task) => SizedBox(
                                              height: rowHeight,
                                              child: Row(
                                                children: [
                                                  _taskRow(task),
                                                  _chartRow(task, chartWidth),
                                                ],
                                              ),
                                            ),
                                          )
                                          .toList(),
                                    ),
                                    Positioned(
                                      left: tableWidth,
                                      top: 0,
                                      width: chartWidth,
                                      height: widget.tasks.length * rowHeight,
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          painter: DependencyPainter(
                                            tasks: widget.tasks,
                                            start: widget.project.start,
                                            weekWidth: weekWidth,
                                            highlight: widget.critical,
                                            demo: widget.project.isDemo,
                                            palette: palette,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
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
    decoration: BoxDecoration(
      color: palette.surfaceVariant,
      border: Border(
        right: BorderSide(color: palette.border),
        bottom: BorderSide(color: palette.border),
      ),
    ),
    child: Row(
      children: [
        _cell('ID', 40, center: true, header: true),
        _cell('任务名称  ↕', 219, header: true),
        _cell('工期', 56, header: true),
        _cell('开始', 82, header: true),
        _cell('完成', 82, header: true),
        _cell('前置', 56, header: true),
        if (widget.showResources)
          ResourceFilterHeader(
            label: '资源',
            width: 104,
            resources: widget.resourceOptions,
            value: widget.resourceFilter,
            onChanged: widget.onResourceFilterChanged,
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
        width: tableWidth,
        height: rowHeight,
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(color: palette.border),
            bottom: BorderSide(color: palette.rowBorder),
          ),
        ),
        child: Row(
          children: [
            _cell('${task.id}', 40, center: true, color: palette.muted),
            SizedBox(
              width: 219,
              child: Padding(
                padding: const EdgeInsets.only(left: 5, right: 10),
                child: TaskName(
                  task: task,
                  collapsed: widget.collapsed.contains(task.id),
                  onToggle: () => widget.onToggle(task),
                  highlightCritical: widget.critical,
                ),
              ),
            ),
            _cell(task.duration, 56),
            _cell(dateLabel(task.start), 82),
            _cell(dateLabel(task.finish), 82),
            _cell(
              task.predecessor.isEmpty ? '—' : task.predecessor,
              56,
              color: palette.primary,
            ),
            if (widget.showResources)
              _cell(
                task.resource.isEmpty ? '—' : task.resource,
                104,
                color: palette.muted,
              ),
          ],
        ),
      ),
    ),
  );

  Widget _timelineHeader(double width) {
    final months = <(String, int)>[];
    for (var i = 0; i < weeks; i++) {
      final date = widget.project.start.add(Duration(days: i * 7));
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
                final date = widget.project.start.add(Duration(days: i * 7));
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
    final left =
        task.start.difference(widget.project.start).inDays / 7 * weekWidth;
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
            child: CustomPaint(painter: GridPainter(weekWidth, palette)),
          ),
          if (widget.baseline &&
              !task.milestone &&
              (widget.project.isDemo || task.hasBaseline))
            Positioned(
              left: task.hasBaseline
                  ? task.baselineStart!
                            .difference(widget.project.start)
                            .inDays /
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
  GridPainter(this.weekWidth, this.palette);
  final double weekWidth;
  final LensPalette palette;
  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = palette.rowBorder
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += weekWidth) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
    }
  }

  @override
  bool shouldRepaint(GridPainter oldDelegate) =>
      weekWidth != oldDelegate.weekWidth || palette != oldDelegate.palette;
}

class DependencyPainter extends CustomPainter {
  DependencyPainter({
    required this.tasks,
    required this.start,
    required this.weekWidth,
    required this.highlight,
    required this.palette,
    this.demo = false,
  });
  final List<ProjectTask> tasks;
  final DateTime start;
  final double weekWidth;
  final LensPalette palette;
  final bool highlight, demo;
  @override
  void paint(Canvas canvas, Size size) {
    final index = {for (var i = 0; i < tasks.length; i++) tasks[i].id: i};
    for (var i = 0; i < tasks.length; i++) {
      final task = tasks[i];
      if (task.summary) continue;
      for (final link in task.links) {
        final prev = index[link.id];
        if (prev == null || tasks[prev].summary) continue;
        final source = tasks[prev];
        final fromStart =
            link.type == 'START_START' || link.type == 'START_FINISH';
        final toFinish =
            link.type == 'FINISH_FINISH' || link.type == 'START_FINISH';
        final x1 =
            (fromStart
                ? source.start.difference(start).inDays
                : source.finish.difference(start).inDays +
                      (source.milestone
                          ? 0
                          : demo
                          ? 3
                          : 1)) /
            7 *
            weekWidth;
        final x2 =
            (toFinish
                ? task.finish.difference(start).inDays +
                      (task.milestone
                          ? 0
                          : demo
                          ? 3
                          : 1)
                : task.start.difference(start).inDays) /
            7 *
            weekWidth;
        final y1 = prev * 34.0 + 17, y2 = i * 34.0 + 17;
        final paint = Paint()
          ..color = task.critical && highlight
              ? palette.red.withValues(alpha: palette.isDark ? .75 : .5)
              : palette.isDark
              ? palette.muted
              : const Color(0xFFADB5CA)
          ..strokeWidth = .9
          ..style = PaintingStyle.stroke;
        final path = Path()..moveTo(x1, y1);
        if (x2 > x1 + 10) {
          path
            ..lineTo(x1 + 6, y1)
            ..lineTo(x1 + 6, y2)
            ..lineTo(x2 - 2, y2);
        } else {
          path
            ..lineTo(x1 + 5, y1)
            ..lineTo(x1 + 5, y1 + 15)
            ..lineTo(math.max(2, x2 - 7), y1 + 15)
            ..lineTo(math.max(2, x2 - 7), y2)
            ..lineTo(x2 - 2, y2);
        }
        canvas.drawPath(path, paint);
        canvas.drawPath(
          Path()
            ..moveTo(x2 - 5, y2 - 3)
            ..lineTo(x2 - 2, y2)
            ..lineTo(x2 - 5, y2 + 3),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(DependencyPainter oldDelegate) => true;
}
