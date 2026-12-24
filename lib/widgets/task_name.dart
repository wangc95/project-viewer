import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import 'design_system.dart';
import 'task_color_picker.dart';

class TaskName extends StatelessWidget {
  const TaskName({
    super.key,
    required this.task,
    this.collapsed = false,
    this.onToggle,
    this.highlightCritical = true,
    this.indent = true,
  });
  final ProjectTask task;
  final bool collapsed, highlightCritical, indent;
  final VoidCallback? onToggle;
  @override
  Widget build(BuildContext context) {
    final palette = LensColors.of(context);
    final customColor = parseTaskColor(task.fontColor);
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: EdgeInsets.only(
          left: indent
              ? ((task.level - 1).clamp(0, 8) * 12.0)
                    .clamp(
                      0,
                      (constraints.maxWidth - 100).clamp(0, double.infinity),
                    )
                    .toDouble()
              : 0,
        ),
        child: Row(
          children: [
            if (task.summary)
              InkWell(
                onTap: onToggle,
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Icon(
                    collapsed
                        ? Icons.chevron_right_rounded
                        : Icons.expand_more_rounded,
                    size: 17,
                    color: palette.text,
                  ),
                ),
              ),
            Icon(
              task.summary
                  ? Icons.folder_outlined
                  : task.milestone
                  ? Icons.diamond_outlined
                  : Icons.schedule_rounded,
              size: task.summary ? 15 : 12,
              color: task.milestone
                  ? palette.amber
                  : task.critical && highlightCritical
                  ? palette.red
                  : palette.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Tooltip(
                message: task.name,
                child: Text(
                  task.name,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: task.summary
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color:
                        customColor ??
                        (task.critical && highlightCritical
                            ? palette.isDark
                                  ? palette.red
                                  : const Color(0xFFB91C1C)
                            : palette.ink),
                  ),
                ),
              ),
            ),
            if (task.critical && highlightCritical)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Icon(
                  Icons.local_fire_department_outlined,
                  size: 12,
                  color: palette.red,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
