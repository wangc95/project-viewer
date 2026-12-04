import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../widgets/design_system.dart';
import '../widgets/task_name.dart';
import '../widgets/resource_filter_header.dart';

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
    this.resourceOptions = const [],
    this.resourceFilter,
    this.onResourceFilterChanged,
  });
  final List<ProjectTask> tasks;
  final List<String> resourceOptions;
  final String? resourceFilter;
  final ValueChanged<String?>? onResourceFilterChanged;
  final Set<int> collapsed;
  final ValueChanged<ProjectTask> onToggle, onSelect;
  final int? selectedId;
  final bool dense, showResources, showNotes;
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

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(1100.0, constraints.maxWidth);
        final noteWidth = width - 922 + (widget.showResources ? 0 : 140);
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.border),
            borderRadius: BorderRadius.circular(12),
          ),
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
                    _header(noteWidth),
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
                              child: ListView.builder(
                                controller: vertical,
                                itemCount: widget.tasks.length,
                                itemExtent: widget.dense ? 32 : 40,
                                itemBuilder: (context, index) =>
                                    _row(widget.tasks[index], noteWidth),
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
    ),
  );

  Widget _cell(
    String text,
    double width, {
    Color? color,
    bool header = false,
    bool center = false,
  }) => SizedBox(
    width: width,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: center ? 0 : 8),
      child: Text(
        text,
        overflow: TextOverflow.ellipsis,
        textAlign: center ? TextAlign.center : TextAlign.left,
        style: TextStyle(
          fontSize: header ? 11 : 12,
          color: color ?? palette.text,
          fontWeight: header ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    ),
  );

  Widget _header(double noteWidth) => Container(
    height: 42,
    decoration: BoxDecoration(
      color: palette.surfaceVariant,
      border: Border(bottom: BorderSide(color: palette.border)),
    ),
    child: Row(
      children: [
        _cell('ID', 48, header: true, center: true),
        _cell('模式', 40, header: true),
        _cell('任务名称', 250, header: true),
        _cell('工期', 66, header: true),
        _cell('开始日期', 92, header: true),
        _cell('完成日期', 92, header: true),
        _cell('前置任务', 84, header: true),
        if (widget.showResources)
          ResourceFilterHeader(
            label: '资源名称',
            width: 140,
            resources: widget.resourceOptions,
            value: widget.resourceFilter,
            onChanged: widget.onResourceFilterChanged,
          ),
        _cell('完成百分比', 110, header: true),
        _cell(widget.showNotes ? '备注' : '', noteWidth, header: true),
      ],
    ),
  );

  Widget _row(ProjectTask task, double noteWidth) => Material(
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
            _cell('${task.id}', 48, color: palette.muted, center: true),
            SizedBox(
              width: 40,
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
            SizedBox(
              width: 250,
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: TaskName(
                  task: task,
                  collapsed: widget.collapsed.contains(task.id),
                  onToggle: () => widget.onToggle(task),
                ),
              ),
            ),
            _cell(task.duration, 66),
            _cell(dateLabel(task.start), 92),
            _cell(dateLabel(task.finish), 92),
            _cell(
              task.predecessor.isEmpty ? '—' : task.predecessor,
              84,
              color: palette.primary,
            ),
            if (widget.showResources)
              SizedBox(width: 140, child: _resource(task.resource)),
            SizedBox(
              width: 110,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, right: 12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      child: ProgressTrack(
                        task.progress,
                        color: task.progress == 100
                            ? palette.green
                            : palette.primary,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '${task.progress}%',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: task.progress == 100
                              ? palette.green
                              : palette.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _cell(
              widget.showNotes
                  ? task.summary
                        ? '${task.progress == 100 ? '已完成' : '阶段汇总'} · ${task.duration}'
                        : task.notes
                  : '',
              noteWidth,
              color: palette.muted,
            ),
          ],
        ),
      ),
    ),
  );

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
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: palette.text),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}
