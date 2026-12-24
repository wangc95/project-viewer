import 'package:material_ui/material_ui.dart';

import '../models/mpp_resource_change.dart';
import '../models/project.dart';
import 'design_system.dart';

Future<MppResourceChange?> showResourceEditor(
  BuildContext context, {
  ProjectResource? resource,
  required List<ProjectResource> resources,
}) => showDialog<MppResourceChange>(
  context: context,
  builder: (context) =>
      _ResourceEditor(resource: resource, resources: resources),
);

class _ResourceEditor extends StatefulWidget {
  const _ResourceEditor({required this.resource, required this.resources});

  final ProjectResource? resource;
  final List<ProjectResource> resources;

  @override
  State<_ResourceEditor> createState() => _ResourceEditorState();
}

class _ResourceEditorState extends State<_ResourceEditor> {
  late final name = TextEditingController(text: widget.resource?.name ?? '');
  late final group = TextEditingController(text: widget.resource?.group ?? '');
  late final units = TextEditingController(
    text: widget.resource?.maxUnits?.toString() ?? '',
  );
  late final rate = TextEditingController(
    text: widget.resource?.standardRate?.toString() ?? '',
  );
  late final rateUnit = TextEditingController(
    text: widget.resource?.rateUnit ?? 'h',
  );
  late String type = widget.resource?.type ?? 'work';
  String? error;

  @override
  void dispose() {
    name.dispose();
    group.dispose();
    units.dispose();
    rate.dispose();
    rateUnit.dispose();
    super.dispose();
  }

  void submit() {
    final cleanName = name.text.trim();
    final cleanGroup = group.text.trim();
    final cleanRateUnit = rateUnit.text.trim();
    final maxUnits = units.text.trim().isEmpty
        ? null
        : double.tryParse(units.text.trim());
    final standardRate = rate.text.trim().isEmpty
        ? null
        : double.tryParse(rate.text.trim());
    if (cleanName.isEmpty) {
      setState(() => error = '资源名称不能为空。');
      return;
    }
    if (widget.resources.any(
      (item) =>
          item.uid != widget.resource?.uid &&
          item.name.trim().toLowerCase() == cleanName.toLowerCase(),
    )) {
      setState(() => error = '资源名称已存在。');
      return;
    }
    if ((units.text.trim().isNotEmpty &&
            (maxUnits == null || !maxUnits.isFinite || maxUnits <= 0)) ||
        (rate.text.trim().isNotEmpty &&
            (standardRate == null ||
                !standardRate.isFinite ||
                standardRate < 0))) {
      setState(() => error = '最大单位必须大于 0，标准费率必须为非负数。');
      return;
    }
    Navigator.pop(
      context,
      MppResourceChange(
        operation: widget.resource == null
            ? MppResourceOperation.add
            : MppResourceOperation.edit,
        uids: widget.resource == null ? const [] : [widget.resource!.uid],
        name: cleanName,
        type: type,
        group: cleanGroup.isEmpty ? null : cleanGroup,
        maxUnits: maxUnits,
        standardRate: standardRate,
        rateUnit: cleanRateUnit.isEmpty ? 'h' : cleanRateUnit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.resource == null ? '新增资源' : '编辑资源'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            autofocus: true,
            decoration: lensFieldDecoration(context, '资源名称'),
            onChanged: (_) => setState(() => error = null),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: type,
            decoration: lensFieldDecoration(context, '资源类型'),
            items: const [
              DropdownMenuItem(value: 'work', child: Text('工时资源')),
              DropdownMenuItem(value: 'material', child: Text('材料资源')),
              DropdownMenuItem(value: 'cost', child: Text('成本资源')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => type = value);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: group,
            decoration: lensFieldDecoration(context, '资源组'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: units,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: lensFieldDecoration(context, '最大单位（%）'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: rate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: lensFieldDecoration(context, '标准费率'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: rateUnit,
                  decoration: lensFieldDecoration(context, '单位'),
                ),
              ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                error!,
                style: TextStyle(color: LensColors.of(context).red),
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      LensButton('取消', onPressed: () => Navigator.pop(context)),
      LensButton('保存', onPressed: submit),
    ],
  );
}
