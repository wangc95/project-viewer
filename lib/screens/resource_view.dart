import 'package:material_ui/material_ui.dart';

import '../models/mpp_resource_change.dart';
import '../models/project.dart';
import '../models/resource_usage.dart';
import '../services/mpp_edit_session.dart';
import '../widgets/design_system.dart';
import '../widgets/resource_editor_dialog.dart';

enum ResourceSubView { sheet, usage, charts }

class ResourceView extends StatefulWidget {
  const ResourceView({
    super.key,
    required this.project,
    required this.onSelectTask,
    this.onResourceChange,
  });

  final Project project;
  final ValueChanged<ProjectTask> onSelectTask;
  final Future<void> Function(MppResourceChange)? onResourceChange;

  @override
  State<ResourceView> createState() => ResourceViewState();
}

class ResourceViewState extends State<ResourceView> {
  ResourceSubView subView = ResourceSubView.sheet;
  ResourceScale scale = ResourceScale.week;
  String search = '';
  int? resourceUid;
  bool overallocatedOnly = false;
  bool hideUnnamedResources = false;
  final Set<int> selectedResourceUids = {};
  bool resourceMutationBusy = false;
  int bucketOffset = 0;
  late ResourceUsage usage;
  final searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    usage = ResourceUsage(widget.project);
  }

  @override
  void didUpdateWidget(covariant ResourceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project != widget.project) {
      usage = ResourceUsage(widget.project);
      resourceUid = null;
      bucketOffset = 0;
    }
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  List<ResourceRow> get rows {
    final query = search.trim().toLowerCase();
    return usage.rows
        .where((row) {
          final matchesQuery =
              query.isEmpty ||
              '${row.resource.name} ${row.resource.group ?? ''}'
                  .toLowerCase()
                  .contains(query);
          return (!hideUnnamedResources ||
                  row.resource.name.trim().isNotEmpty) &&
              matchesQuery &&
              (resourceUid == null || row.resource.uid == resourceUid) &&
              (!overallocatedOnly || row.overloaded);
        })
        .toList(growable: false);
  }

  String get _scaleLabel => switch (scale) {
    ResourceScale.day => '日',
    ResourceScale.week => '周',
    ResourceScale.month => '月',
  };

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final currentRows = rows;
    return Column(
      children: [
        _toolbar(colors, currentRows),
        Expanded(
          child: switch (subView) {
            ResourceSubView.sheet => _sheet(colors, currentRows),
            ResourceSubView.usage => _usageMatrix(colors, currentRows),
            ResourceSubView.charts => _charts(colors, currentRows),
          },
        ),
        _status(colors, currentRows),
      ],
    );
  }

  Widget _toolbar(LensPalette colors, List<ResourceRow> currentRows) =>
      Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _subViewButton(
                colors,
                ResourceSubView.sheet,
                '资源工作表',
                Icons.tune_rounded,
              ),
              const SizedBox(width: 8),
              _subViewButton(
                colors,
                ResourceSubView.usage,
                '资源使用状况',
                Icons.grid_on_outlined,
              ),
              const SizedBox(width: 8),
              _subViewButton(
                colors,
                ResourceSubView.charts,
                '资源图表',
                Icons.bar_chart_rounded,
              ),
              if (subView == ResourceSubView.usage) ...[
                const SizedBox(width: 12),
                Container(width: 1, height: 24, color: colors.border),
                const SizedBox(width: 12),
                SegmentedButton<ResourceScale>(
                  segments: const [
                    ButtonSegment(value: ResourceScale.week, label: Text('周')),
                    ButtonSegment(value: ResourceScale.day, label: Text('日')),
                    ButtonSegment(value: ResourceScale.month, label: Text('月')),
                  ],
                  selected: {scale},
                  showSelectedIcon: false,
                  onSelectionChanged: (value) => setState(() {
                    scale = value.single;
                    bucketOffset = 0;
                  }),
                  style: ButtonStyle(
                    textStyle: const WidgetStatePropertyAll(
                      TextStyle(fontSize: 11),
                    ),
                    visualDensity: VisualDensity.compact,
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Tooltip(
                  message: '容量按每周工作时间和资源最大单位估算；分时工时只显示源文件数据。',
                  child: LensButton(
                    '工时（小时）',
                    icon: Icons.info_outline_rounded,
                    onPressed: () => showInformation(
                      context,
                      '工时与容量口径',
                      '工时仅来自源文件的分配和分时数据。容量按项目每周工作时间、周一至周五及资源最大单位估算，不包含节假日或资源专属日历；缺失值显示为 —。',
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 12),
              PopupMenuButton<int>(
                tooltip: '筛选资源',
                initialValue: resourceUid ?? 0,
                onSelected: (value) =>
                    setState(() => resourceUid = value == 0 ? null : value),
                itemBuilder: (context) => [
                  const PopupMenuItem(value: 0, child: Text('全部资源')),
                  ...usage.rows
                      .where(
                        (row) =>
                            !hideUnnamedResources ||
                            row.resource.name.trim().isNotEmpty,
                      )
                      .map(
                        (row) => PopupMenuItem(
                          value: row.resource.uid,
                          child: Text(row.resource.name),
                        ),
                      ),
                ],
                child: _filterButton(colors),
              ),
              const SizedBox(width: 8),
              _unnamedToggle(colors),
              const SizedBox(width: 8),
              _overallocatedToggle(colors),
              if (subView == ResourceSubView.sheet &&
                  widget.onResourceChange != null) ...[
                const SizedBox(width: 12),
                LensButton(
                  '新增资源',
                  icon: Icons.person_add_alt_1_outlined,
                  onPressed: resourceMutationBusy
                      ? null
                      : () => _editResource(),
                ),
                if (selectedResourceUids.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  LensButton(
                    '删除 ${selectedResourceUids.length} 项',
                    icon: Icons.delete_outline,
                    color: colors.red,
                    onPressed: resourceMutationBusy ? null : _deleteResources,
                  ),
                ],
              ],
              if (subView == ResourceSubView.sheet) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 190,
                  child: SearchBox(
                    hint: '搜索资源名称',
                    controller: searchController,
                    onChanged: (value) => setState(() => search = value),
                    width: 190,
                  ),
                ),
              ],
            ],
          ),
        ),
      );

  Widget _subViewButton(
    LensPalette colors,
    ResourceSubView target,
    String label,
    IconData icon,
  ) {
    final selected = subView == target;
    return TextButton.icon(
      onPressed: () => setState(() => subView = target),
      icon: Icon(icon, size: 15),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: selected ? colors.primary : colors.text,
        backgroundColor: selected ? colors.lavender : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }

  Widget _filterButton(LensPalette colors) => Container(
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 11),
    decoration: BoxDecoration(
      border: Border.all(color: colors.border),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.filter_list_rounded, size: 15, color: colors.text),
        const SizedBox(width: 6),
        Text(
          resourceUid == null
              ? '全部资源'
              : usage.rows
                        .where((row) => row.resource.uid == resourceUid)
                        .firstOrNull
                        ?.resource
                        .name ??
                    '资源',
          style: TextStyle(fontSize: 11, color: colors.text),
        ),
        const SizedBox(width: 4),
        Icon(Icons.expand_more_rounded, size: 15, color: colors.muted),
      ],
    ),
  );

  Widget _unnamedToggle(LensPalette colors) => InkWell(
    onTap: () => setState(() => hideUnnamedResources = !hideUnnamedResources),
    borderRadius: BorderRadius.circular(6),
    child: Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: hideUnnamedResources ? colors.lavender : Colors.transparent,
        border: Border.all(
          color: hideUnnamedResources
              ? colors.primary.withValues(alpha: .35)
              : colors.border,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 28,
            height: 16,
            padding: const EdgeInsets.all(2),
            alignment: hideUnnamedResources
                ? Alignment.centerRight
                : Alignment.centerLeft,
            decoration: BoxDecoration(
              color: hideUnnamedResources ? colors.primary : colors.track,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Container(
              width: 12,
              height: 12,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '隐藏未命名',
            style: TextStyle(
              fontSize: 11,
              color: hideUnnamedResources ? colors.primary : colors.text,
              fontWeight: hideUnnamedResources
                  ? FontWeight.w600
                  : FontWeight.w400,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _overallocatedToggle(LensPalette colors) {
    final count = usage.rows
        .where(
          (row) => !hideUnnamedResources || row.resource.name.trim().isNotEmpty,
        )
        .where((row) => row.overloaded)
        .length;
    return InkWell(
      onTap: () => setState(() => overallocatedOnly = !overallocatedOnly),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: overallocatedOnly
              ? colors.criticalBackground
              : Colors.transparent,
          border: Border.all(
            color: overallocatedOnly
                ? colors.red.withValues(alpha: .35)
                : colors.border,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 28,
              height: 16,
              padding: const EdgeInsets.all(2),
              alignment: overallocatedOnly
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: overallocatedOnly ? colors.red : colors.track,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Container(
                width: 12,
                height: 12,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '过度分配 $count',
              style: TextStyle(
                fontSize: 11,
                color: count == 0 ? colors.text : colors.red,
                fontWeight: count == 0 ? FontWeight.w400 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheet(LensPalette colors, List<ResourceRow> currentRows) =>
      LayoutBuilder(
        builder: (context, constraints) {
          final usageBuckets = usage.buckets(ResourceScale.week, limit: 8);
          final table = _resourceTable(colors, currentRows, usageBuckets);
          final analysis = _sheetAnalysis(colors, currentRows, usageBuckets);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            child: Column(
              children: [
                _summaryCards(colors, currentRows),
                const SizedBox(height: 16),
                if (constraints.maxWidth >= 1140)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 7, child: table),
                      const SizedBox(width: 16),
                      SizedBox(width: 360, child: analysis),
                    ],
                  )
                else
                  Column(
                    children: [table, const SizedBox(height: 16), analysis],
                  ),
              ],
            ),
          );
        },
      );

  Widget _summaryCards(LensPalette colors, List<ResourceRow> currentRows) {
    final totals = currentRows.map((row) => row.workHours).whereType<double>();
    final work = totals.isEmpty
        ? null
        : totals.fold<double>(0, (a, b) => a + b);
    final costs = currentRows.map((row) => row.cost).whereType<double>();
    final cost = costs.isEmpty ? null : costs.fold<double>(0, (a, b) => a + b);
    final materials = currentRows
        .where((row) => row.resource.type == 'material')
        .length;
    final overloads = currentRows.where((row) => row.overloaded).length;
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = constraints.maxWidth < 620 ? 2 : 4;
        final width = (constraints.maxWidth - 16 * (count - 1)) / count;
        return Wrap(
          spacing: 16,
          runSpacing: 12,
          children: [
            _metric(
              colors,
              '资源总数',
              '${currentRows.length}',
              '$materials 个材料',
              Icons.people_outline,
              colors.primary,
              width,
            ),
            _metric(
              colors,
              '计划总工时',
              _hours(work),
              '已知分配工作量',
              Icons.schedule_rounded,
              colors.teal,
              width,
            ),
            _metric(
              colors,
              '过度分配资源',
              '$overloads',
              '按估算工作容量',
              Icons.warning_amber_rounded,
              colors.red,
              width,
            ),
            _metric(
              colors,
              '资源总成本',
              cost == null ? '—' : _money(cost),
              '仅汇总已知费率/成本',
              Icons.payments_outlined,
              colors.amber,
              width,
            ),
          ],
        );
      },
    );
  }

  double? _knownWork(List<ResourceRow> currentRows) {
    final values = currentRows.map((row) => row.workHours).whereType<double>();
    return values.isEmpty ? null : values.fold<double>(0, (a, b) => a + b);
  }

  double? _peak(List<ResourceRow> currentRows) {
    final values = currentRows.map((row) => row.peakLoad).whereType<double>();
    return values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);
  }

  Widget _metric(
    LensPalette colors,
    String label,
    String value,
    String hint,
    IconData icon,
    Color color,
    double width,
  ) => SizedBox(
    width: width,
    height: 102,
    child: LensCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 11, color: colors.text),
                ),
              ),
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(icon, size: 14, color: color),
              ),
            ],
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  value,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    color: colors.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hint,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 9, color: colors.muted),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _resourceTable(
    LensPalette colors,
    List<ResourceRow> currentRows,
    List<ResourceBucket> buckets,
  ) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: constraints.maxWidth < 860 ? 860 : constraints.maxWidth,
        child: LensCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _cardHeader(colors, '资源工作表', currentRows.length, '名称、分配和负荷摘要'),
              Container(
                height: 40,
                color: colors.surfaceVariant,
                child: Row(
                  children: [
                    if (widget.onResourceChange != null)
                      _headerCell('选择', 42, colors),
                    _headerCell('资源名称', 180, colors, inset: true),
                    _headerCell('类型', 68, colors),
                    _headerCell('最大单位', 82, colors),
                    _headerCell('标准费率', 96, colors),
                    _headerCell('工时', 84, colors),
                    _headerCell('成本', 96, colors),
                    Expanded(
                      child: _headerCell('负荷分布', null, colors, inset: true),
                    ),
                  ],
                ),
              ),
              if (currentRows.isEmpty)
                _empty(colors, '没有匹配的资源')
              else
                ...currentRows.map((row) => _resourceRow(colors, row, buckets)),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _cardHeader(
    LensPalette colors,
    String title,
    int count,
    String hint,
  ) => Container(
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: colors.border)),
    ),
    child: Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: colors.ink,
          ),
        ),
        const SizedBox(width: 8),
        LensBadge(
          '$count',
          background: colors.surfaceVariant,
          color: colors.text,
        ),
        const Spacer(),
        Icon(Icons.info_outline_rounded, size: 13, color: colors.muted),
        const SizedBox(width: 5),
        Text(hint, style: TextStyle(fontSize: 10, color: colors.muted)),
      ],
    ),
  );

  Widget _headerCell(
    String label,
    double? width,
    LensPalette colors, {
    bool inset = false,
  }) {
    final child = Padding(
      padding: EdgeInsets.only(left: inset ? 14 : 4),
      child: Text(
        label,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: colors.text,
        ),
      ),
    );
    return width == null ? child : SizedBox(width: width, child: child);
  }

  Widget _resourceRow(
    LensPalette colors,
    ResourceRow row,
    List<ResourceBucket> buckets,
  ) {
    final resource = row.resource;
    final label = resource.name.trim().isEmpty ? '未命名资源' : resource.name;
    final cells = row.cells(buckets);
    return InkWell(
      onTap: row.tasks.isEmpty ? null : () => _selectTasks(row),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.rowBorder)),
        ),
        child: Row(
          children: [
            if (widget.onResourceChange != null)
              SizedBox(
                width: 42,
                child: Checkbox(
                  value: selectedResourceUids.contains(resource.uid),
                  visualDensity: VisualDensity.compact,
                  onChanged: (selected) => setState(() {
                    if (selected == true) {
                      selectedResourceUids.add(resource.uid);
                    } else {
                      selectedResourceUids.remove(resource.uid);
                    }
                  }),
                ),
              ),
            SizedBox(
              width: 180,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: colors.lavender,
                      child: Text(
                        label.characters.first,
                        style: TextStyle(fontSize: 10, color: colors.primary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colors.ink,
                            ),
                          ),
                          if ((resource.group ?? '').isNotEmpty)
                            Text(
                              resource.group!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9,
                                color: colors.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 68,
              child: LensBadge(
                _resourceType(resource),
                background: colors.lavender,
                color: colors.primary,
              ),
            ),
            SizedBox(
              width: 82,
              child: Text(
                resource.maxUnits == null
                    ? '—'
                    : '${_number(resource.maxUnits!)}%',
                style: TextStyle(fontSize: 10, color: colors.text),
              ),
            ),
            SizedBox(
              width: 96,
              child: Text(
                resource.standardRate == null
                    ? '—'
                    : '${_money(resource.standardRate!)}/${resource.rateUnit ?? 'h'}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: colors.text),
              ),
            ),
            SizedBox(
              width: 84,
              child: Text(
                row.workHours == null ? '—' : '${_number(row.workHours!)} h',
                style: TextStyle(fontSize: 10, color: colors.text),
              ),
            ),
            SizedBox(
              width: 96,
              child: Text(
                row.cost == null ? '—' : _money(row.cost!),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: colors.text),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final cell in cells.take(8))
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Tooltip(
                            message: cell.workHours == null
                                ? '分时工时不可用'
                                : '${_number(cell.workHours!)} h${cell.load == null ? '' : ' · ${_number(cell.load!)}%'}',
                            child: Container(
                              height: 14,
                              decoration: BoxDecoration(
                                color: cell.workHours == null
                                    ? colors.track
                                    : cell.overloaded
                                    ? colors.red
                                    : colors.primary.withValues(
                                        alpha:
                                            .25 +
                                            ((cell.load ?? 0).clamp(0, 100) /
                                                140),
                                      ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (cells.isEmpty)
                      Text(
                        '暂无分时数据',
                        style: TextStyle(fontSize: 9, color: colors.muted),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.onResourceChange != null)
              SizedBox(
                width: 40,
                child: IconButton(
                  tooltip: '编辑资源：$label',
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  visualDensity: VisualDensity.compact,
                  onPressed: resourceMutationBusy
                      ? null
                      : () => _editResource(resource),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _editResource([ProjectResource? resource]) async {
    if (widget.onResourceChange == null || resourceMutationBusy) return;
    final change = await showResourceEditor(
      context,
      resource: resource,
      resources: widget.project.resources,
    );
    if (!mounted || change == null) return;
    setState(() => resourceMutationBusy = true);
    try {
      await widget.onResourceChange!(change);
      if (mounted) {
        setState(() {
          resourceMutationBusy = false;
          selectedResourceUids.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${change.operation == MppResourceOperation.add ? '资源已新增' : '资源已更新'}，请点击顶部“保存”或按 Ctrl+S 写入原文件。',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => resourceMutationBusy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is MppWriteException
                  ? error.message
                  : '无法缓存资源修改，请重新打开项目检查。',
            ),
          ),
        );
      }
    }
  }

  Future<void> _deleteResources() async {
    final uids = selectedResourceUids.toList(growable: false);
    if (widget.onResourceChange == null ||
        uids.isEmpty ||
        resourceMutationBusy) {
      return;
    }
    final rows = usage.rows.where((row) => uids.contains(row.resource.uid));
    final assignments = rows.expand((row) => row.assignments).toList();
    final hasHistory = assignments.any(
      (assignment) =>
          (assignment.workHours ?? 0) != 0 ||
          (assignment.cost ?? 0) != 0 ||
          assignment.periods.isNotEmpty,
    );
    if (hasHistory) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('所选资源包含已有工时、成本或分时数据，不能删除。')));
      return;
    }
    final names = rows.map((row) => row.resource.name.trim()).toList();
    final taskNames = rows
        .expand((row) => row.tasks.map((task) => task.name))
        .toSet()
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除 ${uids.length} 项资源'),
        content: Text(
          '确定删除「${names.join('、')}」？'
          '${taskNames.isEmpty ? '' : '\n\n这会同时解除以下任务中的资源分配：${taskNames.join('、')}。'}'
          '\n\n删除将先写入临时文件，点击顶部“保存”后才会替换原 MPP 文件。',
        ),
        actions: [
          LensButton('取消', onPressed: () => Navigator.pop(context, false)),
          LensButton(
            '删除',
            color: LensColors.of(context).red,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => resourceMutationBusy = true);
    try {
      await widget.onResourceChange!(
        MppResourceChange(operation: MppResourceOperation.delete, uids: uids),
      );
      if (mounted) {
        setState(() {
          resourceMutationBusy = false;
          selectedResourceUids.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('资源已删除，请点击顶部“保存”或按 Ctrl+S 写入原文件。')),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => resourceMutationBusy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is MppWriteException
                  ? error.message
                  : '无法缓存资源删除，请重新打开项目检查。',
            ),
          ),
        );
      }
    }
  }

  Widget _sheetAnalysis(
    LensPalette colors,
    List<ResourceRow> currentRows,
    List<ResourceBucket> buckets,
  ) => Column(
    children: [
      _loadChart(colors, currentRows, buckets),
      const SizedBox(height: 16),
      _overloadList(colors, currentRows),
      const SizedBox(height: 16),
      _costBreakdown(colors, currentRows),
    ],
  );

  Widget _loadChart(
    LensPalette colors,
    List<ResourceRow> currentRows,
    List<ResourceBucket> buckets,
  ) {
    final totals = [
      for (var bucketIndex = 0; bucketIndex < buckets.length; bucketIndex++)
        currentRows.fold<double>(
          0,
          (sum, row) =>
              sum + (row.cells(buckets)[bucketIndex].knownWorkHours ?? 0),
        ),
    ];
    final max = totals.fold<double>(0, (a, b) => a > b ? a : b);
    final hasData = currentRows.any(
      (row) => row.cells(buckets).any((cell) => cell.knownWorkHours != null),
    );
    return LensCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '资源负荷',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.ink,
                ),
              ),
              const Spacer(),
              _legend(colors, '已知工时', colors.primary),
              const SizedBox(width: 10),
              _legend(colors, '超载', colors.red),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '按周汇总已导入的分时工时',
            style: TextStyle(fontSize: 10, color: colors.muted),
          ),
          const SizedBox(height: 16),
          if (!hasData)
            SizedBox(
              height: 150,
              child: Center(
                child: Text(
                  '源文件未提供分时工时',
                  style: TextStyle(fontSize: 11, color: colors.muted),
                ),
              ),
            )
          else
            SizedBox(
              height: 150,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < buckets.length; i++)
                    Expanded(
                      child: Tooltip(
                        message: '${buckets[i].label}: ${_number(totals[i])} h',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                _number(totals[i]),
                                style: TextStyle(
                                  fontSize: 8,
                                  color: colors.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: max == 0
                                    ? 2
                                    : (totals[i] / max * 104).clamp(2, 104),
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(3),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                buckets[i].label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 8,
                                  color: colors.muted,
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
        ],
      ),
    );
  }

  Widget _legend(LensPalette colors, String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(fontSize: 9, color: colors.muted)),
    ],
  );

  Widget _overloadList(LensPalette colors, List<ResourceRow> currentRows) {
    final overloaded = currentRows.where((row) => row.overloaded).toList();
    return LensCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, size: 16, color: colors.red),
              const SizedBox(width: 6),
              Text(
                '过度分配预警',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.ink,
                ),
              ),
              const Spacer(),
              LensBadge(
                '${overloaded.length}',
                color: colors.red,
                background: colors.criticalBackground,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (overloaded.isEmpty)
            Text(
              '当前筛选下没有可确认的超载资源',
              style: TextStyle(fontSize: 10, color: colors.muted),
            )
          else
            ...overloaded
                .take(4)
                .map(
                  (row) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 11,
                          backgroundColor: colors.criticalBackground,
                          child: Text(
                            row.resource.name.isEmpty
                                ? '?'
                                : row.resource.name.characters.first,
                            style: TextStyle(fontSize: 9, color: colors.red),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            row.resource.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, color: colors.ink),
                          ),
                        ),
                        Text(
                          row.peakLoad == null
                              ? '—'
                              : '${_number(row.peakLoad!)}%',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: colors.red,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ],
      ),
    );
  }

  Widget _costBreakdown(LensPalette colors, List<ResourceRow> currentRows) {
    final people = currentRows
        .where((row) => row.resource.type == 'work')
        .fold<double?>(
          null,
          (sum, row) => row.cost == null ? sum : (sum ?? 0) + row.cost!,
        );
    final materials = currentRows
        .where((row) => row.resource.type == 'material')
        .fold<double?>(
          null,
          (sum, row) => row.cost == null ? sum : (sum ?? 0) + row.cost!,
        );
    final costs = currentRows
        .map((row) => row.cost)
        .whereType<double>()
        .toList();
    final known = costs.fold<double>(0, (a, b) => a + b);
    final other = currentRows
        .where(
          (row) =>
              row.resource.type != 'work' && row.resource.type != 'material',
        )
        .fold<double?>(
          null,
          (sum, row) => row.cost == null ? sum : (sum ?? 0) + row.cost!,
        );
    return LensCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '成本构成',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.ink,
                ),
              ),
              const Spacer(),
              Text(
                '已知成本 ${costs.isEmpty ? '—' : _money(known)}',
                style: TextStyle(fontSize: 9, color: colors.muted),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _costLine(colors, '工时资源', people, known, colors.primary),
          const SizedBox(height: 11),
          _costLine(colors, '材料资源', materials, known, colors.teal),
          const SizedBox(height: 11),
          _costLine(colors, '其他资源', other, known, colors.amber),
          const SizedBox(height: 12),
          Text(
            '未导入的费率和预算不计入成本分析。',
            style: TextStyle(fontSize: 9, color: colors.muted),
          ),
        ],
      ),
    );
  }

  Widget _costLine(
    LensPalette colors,
    String label,
    double? value,
    double total,
    Color color,
  ) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 10, color: colors.text),
            ),
          ),
          Text(
            value == null ? '—' : _money(value),
            style: TextStyle(fontSize: 10, color: colors.text),
          ),
        ],
      ),
      const SizedBox(height: 5),
      ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: LinearProgressIndicator(
          value: value == null || total <= 0 ? 0 : (value / total).clamp(0, 1),
          minHeight: 6,
          color: color,
          backgroundColor: colors.track,
        ),
      ),
    ],
  );

  Widget _usageMatrix(LensPalette colors, List<ResourceRow> currentRows) {
    const pageSize = 24;
    final buckets = usage.buckets(scale, offset: bucketOffset, limit: pageSize);
    final hasNext = usage
        .buckets(scale, offset: bucketOffset + pageSize, limit: 1)
        .isNotEmpty;
    const nameWidth = 220.0;
    final bucketWidth = scale == ResourceScale.day ? 58.0 : 70.0;
    return Column(
      children: [
        _usageSummary(colors, currentRows),
        HorizontalBar(
          height: 40,
          children: [
            LensButton(
              '上一段',
              icon: Icons.chevron_left,
              onPressed: bucketOffset == 0
                  ? null
                  : () => setState(
                      () => bucketOffset = (bucketOffset - pageSize).clamp(
                        0,
                        bucketOffset,
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Text(
              buckets.isEmpty
                  ? '暂无时间范围'
                  : '${buckets.first.groupLabel} ${buckets.first.label} — ${buckets.last.groupLabel} ${buckets.last.label}',
              style: TextStyle(fontSize: 10, color: colors.text),
            ),
            const SizedBox(width: 12),
            LensButton(
              '下一段',
              icon: Icons.chevron_right,
              onPressed: hasNext
                  ? () => setState(() => bucketOffset += pageSize)
                  : null,
            ),
          ],
        ),
        Expanded(
          child: currentRows.isEmpty
              ? _empty(colors, '没有匹配的资源')
              : Scrollbar(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: nameWidth + bucketWidth * buckets.length + 132,
                      child: Column(
                        children: [
                          _matrixHeader(
                            colors,
                            buckets,
                            nameWidth,
                            bucketWidth,
                          ),
                          Expanded(
                            child: ListView.builder(
                              itemCount: currentRows.length,
                              itemExtent: 46,
                              itemBuilder: (context, index) => _matrixRow(
                                colors,
                                currentRows[index],
                                buckets,
                                nameWidth,
                                bucketWidth,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _usageSummary(LensPalette colors, List<ResourceRow> currentRows) =>
      Container(
        height: 80,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: colors.background,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _summaryItem(
                colors,
                '资源数',
                '${currentRows.length}',
                Icons.people_outline,
              ),
              _verticalDivider(colors),
              _summaryItem(
                colors,
                '总工时',
                _hours(_knownWork(currentRows)),
                Icons.schedule_rounded,
              ),
              _verticalDivider(colors),
              _summaryItem(
                colors,
                '过载资源',
                '${currentRows.where((row) => row.overloaded).length}',
                Icons.warning_amber_rounded,
              ),
              _verticalDivider(colors),
              _summaryItem(
                colors,
                '峰值负荷',
                _peak(currentRows) == null
                    ? '—'
                    : '${_number(_peak(currentRows)!)}%',
                Icons.bolt_outlined,
              ),
              const SizedBox(width: 24),
              Text(
                '标准容量按 ${_number(widget.project.minutesPerWeek / 60)} 小时/周估算',
                style: TextStyle(fontSize: 10, color: colors.muted),
              ),
            ],
          ),
        ),
      );

  Widget _summaryItem(
    LensPalette colors,
    String title,
    String value,
    IconData icon,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: Row(
      children: [
        Icon(icon, size: 16, color: colors.primary),
        const SizedBox(width: 8),
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(fontSize: 9, color: colors.muted)),
            const SizedBox(height: 3),
            Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.ink,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _verticalDivider(LensPalette colors) =>
      Container(width: 1, height: 32, color: colors.border);

  Widget _matrixHeader(
    LensPalette colors,
    List<ResourceBucket> buckets,
    double nameWidth,
    double bucketWidth,
  ) => Column(
    children: [
      Container(
        height: 34,
        color: colors.surfaceVariant,
        child: Row(
          children: [
            SizedBox(
              width: nameWidth,
              child: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Text(
                  '资源名称',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: colors.text,
                  ),
                ),
              ),
            ),
            for (var i = 0; i < buckets.length; i++)
              SizedBox(
                width: bucketWidth,
                child: Center(
                  child: Text(
                    buckets[i].groupLabel,
                    style: TextStyle(fontSize: 9, color: colors.text),
                  ),
                ),
              ),
            SizedBox(
              width: 132,
              child: Center(
                child: Text(
                  '合计 · 负荷',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: colors.text,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      Container(
        height: 32,
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            SizedBox(width: nameWidth),
            for (final bucket in buckets)
              SizedBox(
                width: bucketWidth,
                child: Center(
                  child: Text(
                    bucket.label,
                    style: TextStyle(fontSize: 9, color: colors.muted),
                  ),
                ),
              ),
            const SizedBox(width: 132),
          ],
        ),
      ),
    ],
  );

  Widget _matrixRow(
    LensPalette colors,
    ResourceRow row,
    List<ResourceBucket> buckets,
    double nameWidth,
    double bucketWidth,
  ) {
    final cells = row.cells(buckets);
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.rowBorder)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: nameWidth,
            child: InkWell(
              onTap: row.tasks.isEmpty ? null : () => _selectTasks(row),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 11,
                      backgroundColor: colors.lavender,
                      child: Text(
                        row.resource.name.isEmpty
                            ? '?'
                            : row.resource.name.characters.first,
                        style: TextStyle(fontSize: 9, color: colors.primary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        row.resource.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: colors.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          for (var cellIndex = 0; cellIndex < cells.length; cellIndex++)
            _interactiveCell(
              colors,
              row,
              buckets[cellIndex],
              cells[cellIndex],
              bucketWidth,
            ),
          SizedBox(
            width: 132,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  row.workHours == null ? '—' : '${_number(row.workHours!)} h',
                  style: TextStyle(fontSize: 9, color: colors.text),
                ),
                const SizedBox(width: 6),
                LensBadge(
                  row.peakLoad == null ? '—' : '${_number(row.peakLoad!)}%',
                  color: row.overloaded ? colors.red : colors.primary,
                  background: row.overloaded
                      ? colors.criticalBackground
                      : colors.lavender,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _interactiveCell(
    LensPalette colors,
    ResourceRow row,
    ResourceBucket bucket,
    ResourceCell cell,
    double width,
  ) => SizedBox(
    width: width,
    height: 46,
    child: Tooltip(
      message: cell.workHours == null
          ? '源文件没有完整的此时段分配工时'
          : '${_number(cell.workHours!)} h${cell.load == null ? '' : ' / ${_number(cell.capacityHours ?? 0)} h · ${_number(cell.load!)}%'}',
      child: InkWell(
        onTap: cell.knownWorkHours == null
            ? null
            : () => _selectTasks(row, bucket: bucket),
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: cell.workHours == null
                ? colors.surfaceVariant
                : cell.overloaded
                ? colors.red.withValues(alpha: .85)
                : Color.lerp(
                    colors.lavender,
                    colors.primary,
                    ((cell.load ?? 0) / 100).clamp(.08, .8),
                  ),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Center(
            child: Text(
              cell.workHours == null ? '—' : _number(cell.workHours!),
              style: TextStyle(
                fontSize: 9,
                color: cell.workHours == null
                    ? colors.muted
                    : (cell.load ?? 0) > 55
                    ? Colors.white
                    : colors.ink,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _charts(LensPalette colors, List<ResourceRow> currentRows) {
    final buckets = usage.buckets(ResourceScale.week, limit: 16);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          _usageSummary(colors, currentRows),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final chart = _loadChart(colors, currentRows, buckets);
              final costs = _costBreakdown(colors, currentRows);
              if (constraints.maxWidth > 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: chart),
                    const SizedBox(width: 16),
                    SizedBox(width: 360, child: costs),
                  ],
                );
              }
              return Column(
                children: [chart, const SizedBox(height: 16), costs],
              );
            },
          ),
          const SizedBox(height: 16),
          _resourceLoadList(colors, currentRows),
        ],
      ),
    );
  }

  Widget _resourceLoadList(
    LensPalette colors,
    List<ResourceRow> currentRows,
  ) => LensCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        _cardHeader(colors, '资源负荷对比', currentRows.length, '峰值工时负荷'),
        for (final row in currentRows)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 180,
                  child: Text(
                    row.resource.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: colors.ink),
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: row.peakLoad == null
                          ? 0
                          : (row.peakLoad! / 150).clamp(0, 1),
                      minHeight: 8,
                      color: row.overloaded ? colors.red : colors.primary,
                      backgroundColor: colors.track,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 50,
                  child: Text(
                    row.peakLoad == null ? '—' : '${_number(row.peakLoad!)}%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 10,
                      color: row.overloaded ? colors.red : colors.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  void _selectTasks(ResourceRow row, {ResourceBucket? bucket}) {
    final tasks = bucket == null
        ? row.tasks
        : row.tasks
              .where(
                (task) => row.assignments.any(
                  (assignment) =>
                      assignment.taskUid == task.uid &&
                      assignment.periods.any(
                        (period) =>
                            period.start.isBefore(bucket.finish) &&
                            period.finish.isAfter(bucket.start),
                      ),
                ),
              )
              .toList();
    if (tasks.isEmpty) return;
    if (tasks.length == 1) {
      widget.onSelectTask(tasks.single);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          '${row.resource.name} · 关联任务',
          style: const TextStyle(fontSize: 16),
        ),
        content: SizedBox(
          width: 460,
          height: 300,
          child: ListView(
            children: [
              for (final task in tasks)
                ListTile(
                  dense: true,
                  title: Text(task.name),
                  subtitle: Text(
                    '${dateLabel(task.start)} — ${dateLabel(task.finish)}',
                  ),
                  trailing: const Icon(Icons.chevron_right, size: 16),
                  onTap: () {
                    Navigator.pop(dialogContext);
                    widget.onSelectTask(task);
                  },
                ),
            ],
          ),
        ),
        actions: [
          LensButton('关闭', onPressed: () => Navigator.pop(dialogContext)),
        ],
      ),
    );
  }

  Widget _empty(LensPalette colors, String message) => Padding(
    padding: const EdgeInsets.all(36),
    child: Center(
      child: Text(message, style: TextStyle(fontSize: 12, color: colors.muted)),
    ),
  );

  Widget _status(LensPalette colors, List<ResourceRow> currentRows) =>
      Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            Text(
              '${currentRows.length} 个资源',
              style: TextStyle(fontSize: 10, color: colors.text),
            ),
            const SizedBox(width: 18),
            Text(
              '已知工时 ${_hours(_knownWork(currentRows))}',
              style: TextStyle(fontSize: 10, color: colors.text),
            ),
            if (MediaQuery.sizeOf(context).width >= 600) ...[
              const SizedBox(width: 18),
              Text(
                subView == ResourceSubView.usage
                    ? '时间粒度：$_scaleLabel'
                    : '只读资源汇总',
                style: TextStyle(fontSize: 10, color: colors.muted),
              ),
            ],
            const Spacer(),
            if (usage.overloadedCount > 0 &&
                MediaQuery.sizeOf(context).width >= 600) ...[
              Icon(Icons.warning_amber_rounded, size: 12, color: colors.red),
              const SizedBox(width: 4),
              Text(
                '${usage.overloadedCount} 个可能超载',
                style: TextStyle(fontSize: 10, color: colors.red),
              ),
            ],
          ],
        ),
      );

  String _resourceType(ProjectResource resource) => switch (resource.type) {
    'work' => '工时',
    'material' => '材料',
    'cost' => '成本',
    _ => '资源',
  };

  String _hours(double? value) => value == null ? '—' : '${_number(value)} 小时';

  String _money(double value) {
    final currency = widget.project.currencySymbol ?? '';
    return '$currency${value.toStringAsFixed(2).replaceFirst(RegExp(r'\.00$'), '')}';
  }

  String _number(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);
}
