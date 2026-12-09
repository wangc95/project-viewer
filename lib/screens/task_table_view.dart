import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../models/task_column.dart';
import '../widgets/design_system.dart';
import '../widgets/task_column_header.dart';
import '../widgets/task_name.dart';

class TaskTableView extends StatefulWidget {
  const TaskTableView({
    super.key,
    required this.tasks,
    required this.collapsed,
    required this.onToggle,
    required this.onSelect,
    required this.selectedId,
    this.dense = false,
    this.showResources = true,
    this.showNotes = true,
    this.isEmptyProject = false,
    this.resourceOptions = const [],
    this.resourceFilter,
    this.onResourceFilterChanged,
    this.columnWidths = const {},
    this.columnFilters = const {},
    this.onColumnFilterChanged,
    this.onColumnWidthChanged,
  });
  final Map<TaskColumn, double> columnWidths;
  final Map<TaskColumn, ColumnFilter> columnFilters;
  final void Function(TaskColumn, ColumnFilter?)? onColumnFilterChanged;
  final void Function(TaskColumn, double?)? onColumnWidthChanged;
  final List<ProjectTask> tasks;
  final List<String> resourceOptions;
  final String? resourceFilter;
  final ValueChanged<String?>? onResourceFilterChanged;
  final Set<int> collapsed;
  final ValueChanged<ProjectTask> onToggle, onSelect;
  final int? selectedId;
  final bool dense, showResources, showNotes, isEmptyProject;
  @override
  State<TaskTableView> createState() => _TaskTableViewState();
}

class _TaskTableViewState extends State<TaskTableView> {
  final vertical = ScrollController();
  final horizontal = ScrollController();
  @override
  void dispose() {
    vertical.dispose();
    horizontal.dispose();
    super.dispose();
  }

  LensPalette get palette => LensColors.of(context);

  double _columnWidth(TaskColumn column) {
    final width = widget.columnWidths[column] ?? column.defaultWidth();
    return math.max(
      column.minWidth,
      width.isFinite ? width : column.defaultWidth(),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = TaskColumn.values
          .where(
            (column) =>
                (column != TaskColumn.resource || widget.showResources) &&
                (column != TaskColumn.notes || widget.showNotes),
          )
          .toList(growable: false);
      final widths = {
        for (final column in columns) column: _columnWidth(column),
      };
      final columnsWidth = widths.values.fold(0.0, (sum, width) => sum + width);
      final width = constraints.maxWidth.isFinite
          ? math.max(columnsWidth, constraints.maxWidth)
          : columnsWidth;
      final fillerWidth = width - columnsWidth;
      return Container(
        color: palette.surface,
        child: Scrollbar(
          controller: horizontal,
          thumbVisibility: true,
          notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
          child: SingleChildScrollView(
            controller: horizontal,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              height: constraints.maxHeight,
              child: Column(
                children: [
                  _header(columns, widths, fillerWidth),
                  Expanded(
                    child: widget.tasks.isEmpty
                        ? Center(
                            child: Text(
                              widget.isEmptyProject
                                  ? '没有可显示的任务'
                                  : '没有符合筛选条件的任务',
                              style: TextStyle(color: palette.muted),
                            ),
                          )
                        : Scrollbar(
                            controller: vertical,
                            thumbVisibility: true,
                            child: ListView.builder(
                              controller: vertical,
                              itemCount: widget.tasks.length,
                              itemExtent: widget.dense ? 32 : 40,
                              itemBuilder: (context, index) => _row(
                                widget.tasks[index],
                                columns,
                                widths,
                                fillerWidth,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _cell(
    String text,
    double width, {
    Color? color,
    bool center = false,
  }) => SizedBox(
    width: width,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: center ? 0 : 8),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        textAlign: center ? TextAlign.center : TextAlign.left,
        style: TextStyle(fontSize: 12, color: color ?? palette.text),
      ),
    ),
  );

  Widget _header(
    List<TaskColumn> columns,
    Map<TaskColumn, double> widths,
    double fillerWidth,
  ) => Container(
    height: 42,
    decoration: BoxDecoration(
      color: palette.surfaceVariant,
      border: Border(bottom: BorderSide(color: palette.border)),
    ),
    child: Row(
      children: [
        for (final column in columns)
          TaskColumnHeader(
            column: column,
            width: widths[column]!,
            filter: widget.columnFilters[column],
            onFilterChanged: (value) =>
                widget.onColumnFilterChanged?.call(column, value),
            onWidthChanged: (value) =>
                widget.onColumnWidthChanged?.call(column, value),
            resources: widget.resourceOptions,
            resourceFilter: widget.resourceFilter,
            onResourceFilterChanged: widget.onResourceFilterChanged,
          ),
        if (fillerWidth > 0) SizedBox(width: fillerWidth),
      ],
    ),
  );

  Widget _row(
    ProjectTask task,
    List<TaskColumn> columns,
    Map<TaskColumn, double> widths,
    double fillerWidth,
  ) => Material(
    color: widget.selectedId == task.id
        ? palette.lavender
        : task.summary
        ? palette.surfaceVariant
        : palette.surface,
    child: InkWell(
      onTap: () => widget.onSelect(task),
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.rowBorder)),
        ),
        child: Row(
          children: [
            for (final column in columns)
              _rowCell(task, column, widths[column]!),
            if (fillerWidth > 0) SizedBox(width: fillerWidth),
          ],
        ),
      ),
    ),
  );

  Widget _rowCell(
    ProjectTask task,
    TaskColumn column,
    double width,
  ) => switch (column) {
    TaskColumn.id => _cell(
      '${task.id}',
      width,
      color: palette.muted,
      center: true,
    ),
    TaskColumn.mode => SizedBox(
      width: width,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Icon(
          task.milestone
              ? Icons.diamond_outlined
              : Icons.auto_awesome_motion_outlined,
          size: 14,
          color: task.milestone ? palette.amber : palette.primary,
        ),
      ),
    ),
    TaskColumn.name => SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: TaskName(
          task: task,
          collapsed: widget.collapsed.contains(task.id),
          onToggle: () => widget.onToggle(task),
        ),
      ),
    ),
    TaskColumn.duration => _cell(task.duration, width),
    TaskColumn.start => _cell(dateLabel(task.start), width),
    TaskColumn.finish => _cell(dateLabel(task.finish), width),
    TaskColumn.predecessor => _cell(
      task.predecessor.isEmpty ? '—' : task.predecessor,
      width,
      color: palette.primary,
    ),
    TaskColumn.resource => SizedBox(
      width: width,
      child: _resource(task.resource),
    ),
    TaskColumn.progress => SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 12),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              SizedBox(
                width: math.min(48.0, math.max(0.0, constraints.maxWidth - 40)),
                child: ProgressTrack(
                  task.progress,
                  color: task.progress == 100 ? palette.green : palette.primary,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${task.progress}%',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: task.progress == 100 ? palette.green : palette.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    TaskColumn.notes => _cell(
      task.summary
          ? '${task.progress == 100 ? '已完成' : '阶段汇总'} · ${task.duration}'
          : task.notes,
      width,
      color: palette.muted,
    ),
  };

  Widget _resource(String name) {
    if (name.isEmpty) {
      return Text('—', style: TextStyle(color: palette.muted));
    }
    return Row(
      children: [
        Container(
          width: 19,
          height: 19,
          decoration: BoxDecoration(
            color: palette.lavender,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            name.substring(0, 1),
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color: palette.primary,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: palette.text),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}
