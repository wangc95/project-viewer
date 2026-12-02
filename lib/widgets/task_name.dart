import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import 'design_system.dart';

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
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      left: indent ? (task.level - 1).clamp(0, 8) * 12.0 : 0,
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
                color: LensColors.text,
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
              ? LensColors.amber
              : task.critical && highlightCritical
              ? LensColors.red
              : LensColors.primary,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            task.name,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: task.summary ? FontWeight.w600 : FontWeight.w400,
              color: task.critical && highlightCritical
                  ? const Color(0xFFB91C1C)
                  : LensColors.ink,
            ),
          ),
        ),
        if (task.critical && highlightCritical)
          const Padding(
            padding: EdgeInsets.only(left: 4),
            child: Icon(
              Icons.local_fire_department_outlined,
              size: 12,
              color: LensColors.red,
            ),
          ),
      ],
    ),
  );
}
