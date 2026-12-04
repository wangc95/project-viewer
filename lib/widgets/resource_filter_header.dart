import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

class ResourceFilterHeader extends StatelessWidget {
  const ResourceFilterHeader({
    super.key,
    required this.label,
    required this.width,
    required this.resources,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double width;
  final List<String> resources;
  final String? value;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final selectedLabel = value == null
        ? '全部资源'
        : value!.isEmpty
        ? '未分配'
        : value!;
    return SizedBox(
      width: width,
      child: PopupMenuButton<int>(
        enabled: onChanged != null,
        tooltip: '筛选$label：$selectedLabel',
        onSelected: (index) => onChanged?.call(
          index == -1
              ? null
              : index == -2
              ? ''
              : resources[index],
        ),
        itemBuilder: (context) => [
          CheckedPopupMenuItem(
            value: -1,
            checked: value == null,
            child: const Text('全部资源'),
          ),
          CheckedPopupMenuItem(
            value: -2,
            checked: value == '',
            child: const Text('未分配'),
          ),
          const PopupMenuDivider(),
          for (var index = 0; index < resources.length; index++)
            CheckedPopupMenuItem(
              value: index,
              checked: value == resources[index],
              child: Text(resources[index]),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: value == null ? colors.text : colors.primary,
                  ),
                ),
              ),
              Icon(
                value == null ? Icons.filter_alt_outlined : Icons.filter_alt,
                size: 14,
                color: value == null ? colors.muted : colors.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
