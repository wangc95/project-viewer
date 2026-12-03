import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/project.dart';
import '../widgets/design_system.dart';
import '../widgets/window_controls.dart';
import 'gantt_view.dart';
import 'task_table_view.dart';

enum ProjectView { gantt, table }

enum TaskFilter { all, active, done, pending, critical, milestones }

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({
    super.key,
    required this.project,
    required this.onHome,
    required this.onPick,
    this.showWindowControls = false,
  });
  final Project project;
  final VoidCallback onHome, onPick;
  final bool showWindowControls;
  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  final scaffoldKey = GlobalKey<ScaffoldState>();
  ProjectView view = ProjectView.gantt;
  TaskFilter filter = TaskFilter.all;
  final collapsed = <int>{};
  final searchController = TextEditingController();
  String query = '';
  bool grouped = true, ascending = true, dense = false;
  bool critical = true, baseline = false, milestones = true;
  bool showResources = true, showNotes = true;
  double zoom = 1;
  ProjectTask? selected;
  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  String get filterLabel => switch (filter) {
    TaskFilter.all => '全部任务',
    TaskFilter.active => '进行中',
    TaskFilter.done => '已完成',
    TaskFilter.pending => '未开始',
    TaskFilter.critical => '关键任务',
    TaskFilter.milestones => '里程碑',
  };
  bool matches(ProjectTask task) {
    if (!milestones && task.milestone) return false;
    if (!'${task.name} ${task.resource} ${task.id}'.toLowerCase().contains(
      query.trim().toLowerCase(),
    )) {
      return false;
    }
    return switch (filter) {
      TaskFilter.all => true,
      TaskFilter.active => task.progress > 0 && task.progress < 100,
      TaskFilter.done => task.progress == 100,
      TaskFilter.pending => task.progress == 0,
      TaskFilter.critical => task.critical,
      TaskFilter.milestones => task.milestone,
    };
  }

  List<ProjectTask> get visibleTasks {
    final tasks = widget.project.tasks;
    final result = <ProjectTask>[];
    int? collapsedLevel;
    for (var i = 0; i < tasks.length; i++) {
      final task = tasks[i];
      if (collapsedLevel != null && task.level <= collapsedLevel) {
        collapsedLevel = null;
      }
      if (collapsedLevel != null &&
          grouped &&
          query.isEmpty &&
          filter == TaskFilter.all) {
        continue;
      }
      if (task.summary) {
        if (!grouped) continue;
        final children = <ProjectTask>[];
        for (
          var j = i + 1;
          j < tasks.length && tasks[j].level > task.level;
          j++
        ) {
          children.add(tasks[j]);
        }
        if (matches(task) || children.any(matches)) result.add(task);
        if (collapsed.contains(task.id)) collapsedLevel = task.level;
      } else if (matches(task)) {
        result.add(task);
      }
    }
    if (!grouped) {
      result.sort(
        (a, b) =>
            ascending ? a.start.compareTo(b.start) : b.start.compareTo(a.start),
      );
    }
    return result;
  }

  void toggle(ProjectTask task) => setState(() {
    if (!collapsed.add(task.id)) collapsed.remove(task.id);
  });
  void select(ProjectTask task) {
    setState(() => selected = task);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) scaffoldKey.currentState?.openEndDrawer();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tasks = visibleTasks;
    return Scaffold(
      key: scaffoldKey,
      endDrawer: selected == null ? null : _details(selected!),
      body: Column(
        children: [
          _applicationBar(),
          _viewTabs(),
          _toolbar(),
          if (view == ProjectView.gantt) _readOnlyNotice(),
          Expanded(
            child: view == ProjectView.gantt
                ? GanttView(
                    project: widget.project,
                    tasks: tasks,
                    collapsed: collapsed,
                    onToggle: toggle,
                    onSelect: select,
                    selectedId: selected?.id,
                    critical: critical,
                    baseline: baseline,
                    zoom: zoom,
                    showResources: showResources,
                  )
                : TaskTableView(
                    tasks: tasks,
                    collapsed: collapsed,
                    onToggle: toggle,
                    onSelect: select,
                    selectedId: selected?.id,
                    dense: dense,
                    showResources: showResources,
                    showNotes: showNotes,
                  ),
          ),
          _statusBar(tasks),
        ],
      ),
    );
  }

  Widget _applicationBar() => LayoutBuilder(
    builder: (context, constraints) => WindowDragRegion(
      enabled: widget.showWindowControls,
      child: Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(bottom: BorderSide(color: LensColors.border)),
        ),
        child: Row(
          children: [
            Brand(onTap: widget.onHome, compact: constraints.maxWidth < 600),
            const SizedBox(width: 16),
            Container(width: 1, height: 24, color: LensColors.border),
            const SizedBox(width: 16),
            const Icon(
              Icons.description_outlined,
              size: 18,
              color: LensColors.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Tooltip(
                message: widget.project.name,
                child: Text(
                  widget.project.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            const LensBadge(
              '只读',
              color: LensColors.text,
              background: Color(0xFFF1F3F9),
            ),
            if (constraints.maxWidth > 950 && widget.project.isDemo) ...[
              const SizedBox(width: 8),
              const LensBadge('示例项目'),
            ],
            const SizedBox(width: 16),
            Tooltip(
              message: '打开其他文件',
              child: LensButton(
                '',
                icon: Icons.folder_open_outlined,
                onPressed: widget.onPick,
              ),
            ),
            if (constraints.maxWidth > 700) ...[
              const SizedBox(width: 8),
              LensButton(
                view == ProjectView.table ? '导出表格' : '导出',
                icon: Icons.file_download_outlined,
                onPressed: _export,
              ),
            ],
            const SizedBox(width: 8),
            Tooltip(
              message: '返回欢迎页',
              child: LensButton(
                '',
                icon: Icons.home_outlined,
                onPressed: widget.onHome,
              ),
            ),
            if (widget.showWindowControls) ...[
              const SizedBox(width: 8),
              const WindowControls(),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _viewTabs() => Container(
    width: double.infinity,
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(bottom: BorderSide(color: LensColors.border)),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _tab('甘特图', Icons.view_timeline_outlined, ProjectView.gantt),
          _tab('任务表', Icons.table_chart_outlined, ProjectView.table),
          for (final tab in [
            ('资源', Icons.people_outline),
            ('日历', Icons.calendar_month_outlined),
            ('时间线', Icons.timeline_outlined),
            ('报表', Icons.bar_chart_rounded),
          ])
            Tooltip(
              message: '${tab.$1}视图将在后续版本开放',
              child: SizedBox(
                height: 46,
                child: TextButton(
                  onPressed: null,
                  style: TextButton.styleFrom(
                    disabledForegroundColor: LensColors.muted,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: Row(
                    children: [
                      Icon(tab.$2, size: 16),
                      const SizedBox(width: 6),
                      Text(tab.$1, style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _tab(String name, IconData icon, ProjectView target) => InkWell(
    onTap: () => setState(() => view = target),
    child: Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: view == target ? LensColors.primary : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: view == target ? LensColors.primary : LensColors.text,
          ),
          const SizedBox(width: 6),
          Text(
            name,
            style: TextStyle(
              fontSize: 13,
              fontWeight: view == target ? FontWeight.w600 : FontWeight.w400,
              color: view == target ? LensColors.primary : LensColors.text,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _toolbar() => LayoutBuilder(
    builder: (context, constraints) => HorizontalBar(
      children: [
        if (view == ProjectView.table) ...[
          SearchBox(
            hint: '搜索任务名称…',
            controller: searchController,
            onChanged: (value) => setState(() => query = value),
          ),
          const SizedBox(width: 8),
        ],
        PopupMenuButton<TaskFilter>(
          tooltip: '筛选任务',
          initialValue: filter,
          onSelected: (value) => setState(() => filter = value),
          itemBuilder: (context) => const [
            PopupMenuItem(value: TaskFilter.all, child: Text('全部任务')),
            PopupMenuItem(value: TaskFilter.active, child: Text('进行中')),
            PopupMenuItem(value: TaskFilter.done, child: Text('已完成')),
            PopupMenuItem(value: TaskFilter.pending, child: Text('未开始')),
            PopupMenuItem(value: TaskFilter.critical, child: Text('关键任务')),
            PopupMenuItem(value: TaskFilter.milestones, child: Text('里程碑')),
          ],
          child: _menuButton(filterLabel, Icons.filter_alt_outlined),
        ),
        const SizedBox(width: 8),
        LensButton(
          grouped ? '按阶段分组' : '不分组',
          icon: Icons.account_tree_outlined,
          onPressed: () => setState(() => grouped = !grouped),
        ),
        const SizedBox(width: 8),
        if (view == ProjectView.gantt) ...[
          _toggle(
            '关键路径',
            critical,
            LensColors.red,
            () => setState(() => critical = !critical),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: widget.project.isDemo
                ? '显示示例计划基线'
                : widget.project.hasBaseline
                ? '显示项目保存的基线'
                : '此项目不包含可用基线',
            child: _toggle(
              '基线对比',
              baseline,
              LensColors.text,
              widget.project.hasBaseline
                  ? () => setState(() => baseline = !baseline)
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          _toggle(
            '里程碑',
            milestones,
            LensColors.primary,
            () => setState(() => milestones = !milestones),
          ),
          const SizedBox(width: 20),
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              border: Border.all(color: LensColors.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: '缩小时间轴',
                  onPressed: zoom > .5
                      ? () => setState(() => zoom = (zoom - .25).clamp(.5, 2))
                      : null,
                  icon: const Icon(Icons.remove_circle_outline, size: 16),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 28),
                ),
                SizedBox(
                  width: 88,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 5,
                      ),
                      overlayShape: SliderComponentShape.noOverlay,
                    ),
                    child: Slider(
                      value: zoom,
                      min: .5,
                      max: 2,
                      divisions: 6,
                      onChanged: (value) => setState(() => zoom = value),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '放大时间轴',
                  onPressed: zoom < 2
                      ? () => setState(() => zoom = (zoom + .25).clamp(.5, 2))
                      : null,
                  icon: const Icon(Icons.add_circle_outline, size: 16),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 28),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 7),
                  child: Text('周', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),
        ] else ...[
          LensButton(
            ascending ? '开始日期 ↑' : '开始日期 ↓',
            icon: Icons.sort_rounded,
            onPressed: () => setState(() {
              grouped = false;
              ascending = !ascending;
            }),
          ),
          const SizedBox(width: 16),
          LensButton(
            dense ? '舒适' : '紧凑',
            icon: Icons.density_small_rounded,
            onPressed: () => setState(() => dense = !dense),
          ),
        ],
        const SizedBox(width: 8),
        LensButton(
          '字段设置',
          icon: Icons.view_column_outlined,
          onPressed: _fields,
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: collapsed.isEmpty ? '折叠所有阶段' : '展开所有阶段',
          child: LensButton(
            '',
            icon: collapsed.isEmpty
                ? Icons.unfold_less_rounded
                : Icons.unfold_more_rounded,
            onPressed: () => setState(() {
              if (collapsed.isEmpty) {
                collapsed.addAll(
                  widget.project.tasks.where((t) => t.summary).map((t) => t.id),
                );
              } else {
                collapsed.clear();
              }
            }),
          ),
        ),
        if (query.isNotEmpty || filter != TaskFilter.all) ...[
          const SizedBox(width: 8),
          LensButton(
            '清除筛选',
            color: LensColors.primary,
            quiet: true,
            icon: Icons.close_rounded,
            onPressed: () => setState(() {
              query = '';
              filter = TaskFilter.all;
              milestones = true;
              searchController.clear();
            }),
          ),
        ],
      ],
    ),
  );

  Widget _menuButton(String label, IconData icon) => Container(
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      border: Border.all(color: LensColors.border),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        Icon(icon, size: 15, color: LensColors.text),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: LensColors.text),
        ),
        const SizedBox(width: 6),
        const Icon(
          Icons.expand_more_rounded,
          size: 14,
          color: LensColors.muted,
        ),
      ],
    ),
  );

  Widget _toggle(String label, bool value, Color color, VoidCallback? onTap) =>
      Opacity(
        opacity: onTap == null ? .45 : 1,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: value ? color.withValues(alpha: .09) : Colors.transparent,
              border: Border.all(
                color: value ? Colors.transparent : LensColors.border,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 28,
                  height: 16,
                  padding: const EdgeInsets.all(2),
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: value ? color : const Color(0xFFDCE0EC),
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
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: value ? color : LensColors.text,
                    fontWeight: value ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _readOnlyNotice() => Container(
    height: 34,
    color: const Color(0xFFFEF3C7),
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(
      children: [
        const Icon(
          Icons.info_outline_rounded,
          size: 14,
          color: LensColors.amber,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '当前以只读模式查看，源文件未被修改。关键路径共 ${widget.project.tasks.where((t) => t.critical).length} 个任务。',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Color(0xFF92400E)),
          ),
        ),
        TextButton(
          onPressed: () => showInformation(
            context,
            '只读模式',
            '你可以切换视图、搜索、筛选与导出任务数据。\n\n所有操作均不会修改原始项目文件。',
          ),
          child: const Text(
            '了解只读限制 ›',
            style: TextStyle(fontSize: 11, color: Color(0xFF92400E)),
          ),
        ),
      ],
    ),
  );

  Widget _statusBar(List<ProjectTask> tasks) => HorizontalBar(
    height: 36,
    children: [
      Text(
        view == ProjectView.gantt
            ? '${widget.project.tasks.length} 个任务'
            : '共 ${tasks.where((t) => !t.summary).length} 条任务记录',
        style: const TextStyle(fontSize: 11, color: LensColors.text),
      ),
      const SizedBox(width: 16),
      Text(
        '${widget.project.tasks.where((t) => t.summary).length} 个阶段',
        style: const TextStyle(fontSize: 11, color: LensColors.text),
      ),
      const SizedBox(width: 16),
      const Icon(Icons.diamond_outlined, size: 12, color: LensColors.amber),
      const SizedBox(width: 4),
      Text(
        '${widget.project.tasks.where((t) => t.milestone).length} 个里程碑',
        style: const TextStyle(fontSize: 11, color: LensColors.text),
      ),
      const SizedBox(width: 16),
      Text(
        '整体完成 ${widget.project.progress}%',
        style: const TextStyle(fontSize: 11, color: LensColors.primary),
      ),
      const SizedBox(width: 32),
      Text(
        view == ProjectView.gantt
            ? '缩放 ${(zoom * 100).round()}% · 每周 ${(zoom * 40).round()}px'
            : '${dateLabel(widget.project.start)} — ${dateLabel(widget.project.finish)}',
        style: const TextStyle(fontSize: 11, color: LensColors.muted),
      ),
      const SizedBox(width: 20),
      const Icon(Icons.lock_outline_rounded, size: 11, color: LensColors.muted),
      const SizedBox(width: 4),
      const Text('只读', style: TextStyle(fontSize: 11, color: LensColors.muted)),
    ],
  );

  Widget _details(ProjectTask task) => Drawer(
    width: 400,
    shape: const RoundedRectangleBorder(),
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 12, 18),
            child: Row(
              children: [
                const Icon(
                  Icons.article_outlined,
                  size: 19,
                  color: LensColors.primary,
                ),
                const SizedBox(width: 8),
                const Text(
                  '任务详情',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '关闭任务详情',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      LensBadge('ID ${task.id}'),
                      if (task.summary) const LensBadge('汇总任务'),
                      if (task.milestone)
                        const LensBadge(
                          '里程碑',
                          color: LensColors.amber,
                          background: Color(0xFFFEF3C7),
                        ),
                      if (task.critical)
                        const LensBadge(
                          '关键任务',
                          color: LensColors.red,
                          background: Color(0xFFFEE2E2),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    task.name,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      const Text(
                        '完成进度',
                        style: TextStyle(fontSize: 12, color: LensColors.text),
                      ),
                      const Spacer(),
                      Text(
                        '${task.progress}%',
                        style: const TextStyle(
                          color: LensColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ProgressTrack(task.progress),
                  const SizedBox(height: 28),
                  _detailRow(
                    '开始日期',
                    dateLabel(task.start),
                    Icons.calendar_today_outlined,
                  ),
                  _detailRow(
                    '完成日期',
                    dateLabel(task.finish),
                    Icons.event_available_outlined,
                  ),
                  _detailRow('计划工期', task.duration, Icons.schedule_outlined),
                  _detailRow(
                    '前置任务',
                    task.predecessor.isEmpty ? '无' : task.predecessor,
                    Icons.account_tree_outlined,
                  ),
                  _detailRow(
                    '资源名称',
                    task.resource.isEmpty ? '未分配' : task.resource,
                    Icons.person_outline,
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    '备注',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: LensColors.background,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      task.notes.isEmpty ? '暂无备注' : task.notes,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.8,
                        color: LensColors.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock_outline, size: 13, color: LensColors.muted),
                SizedBox(width: 6),
                Text(
                  '只读模式 · 原始文件保持不变',
                  style: TextStyle(fontSize: 11, color: LensColors.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _detailRow(String label, String value, IconData icon) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Icon(icon, size: 16, color: LensColors.muted),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: LensColors.text),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    ),
  );

  void _fields() => showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, update) => AlertDialog(
        title: const Text(
          '字段设置',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('任务名称、工期和日期', style: TextStyle(fontSize: 13)),
                subtitle: Text('固定显示', style: TextStyle(fontSize: 11)),
                trailing: Icon(Icons.lock_outline, size: 16),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('资源名称', style: TextStyle(fontSize: 13)),
                value: showResources,
                onChanged: (value) {
                  setState(() => showResources = value!);
                  update(() {});
                },
              ),
              if (view == ProjectView.table)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('备注', style: TextStyle(fontSize: 13)),
                  value: showNotes,
                  onChanged: (value) {
                    setState(() => showNotes = value!);
                    update(() {});
                  },
                ),
            ],
          ),
        ),
        actions: [
          LensButton(
            '完成',
            primary: true,
            onPressed: () => Navigator.pop(dialogContext),
          ),
        ],
      ),
    ),
  );

  Future<void> _export() async {
    try {
      final bytes = Uint8List.fromList(utf8.encode(projectCsv(visibleTasks)));
      final result = await FilePicker.saveFile(
        dialogTitle: '导出任务表格',
        fileName:
            '${widget.project.name.replaceFirst(RegExp(r'\.[^.]+$'), '')}-任务表.csv',
        mimeType: 'text/csv',
        bytes: bytes,
      );
      if (!mounted || result == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('任务表格已导出为 CSV，可使用 Excel 打开。')),
      );
    } catch (error) {
      if (mounted) showInformation(context, '导出失败', '无法保存表格，请检查目标文件夹权限后重试。');
    }
  }
}
