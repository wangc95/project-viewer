import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../models/mpp_resource_change.dart';
import '../models/mpp_task_change.dart';
import '../models/project.dart';
import '../models/resource_usage.dart';
import '../models/task_column.dart';
import '../services/mpp_edit_session.dart';
import '../widgets/design_system.dart';
import '../widgets/task_color_picker.dart';
import '../widgets/task_editor_dialog.dart';
import '../widgets/theme_toggle_button.dart';
import '../widgets/window_controls.dart';
import 'gantt_view.dart';
import 'resource_view.dart';
import 'task_table_view.dart';

enum ProjectView { table, gantt, resource }

enum TaskFilter { all, active, done, pending, critical, milestones }

/// Project-scoped preprocessing and the last visibility result.
///
/// [visibleTasks] expects an immutable collapsed set: replace the set when its
/// contents change, so unrelated rebuilds can reuse the result in constant time.
class TaskVisibilityCache {
  TaskVisibilityCache(Project project)
    : _tasks = List<ProjectTask>.unmodifiable(project.tasks) {
    final resources = <String>{};
    final summaries = <int>[];
    _descendantEnds = List<int>.filled(_tasks.length, _tasks.length);
    for (var i = 0; i < _tasks.length; i++) {
      final task = _tasks[i];
      final names = task.resourceNames.toSet();
      _resources.add(names);
      resources.addAll(names);
      _searchText.add('${task.name} ${task.resource} ${task.id}'.toLowerCase());
      _columnValues.add({
        for (final column in TaskColumn.values)
          column: column.value(task).trim().toLowerCase(),
      });
      _predecessors.add(task.links.map((link) => link.id).toSet());
      // A summary's descendants end at the first equal/lower-level task,
      // including non-summary boundaries and irregular level jumps.
      while (summaries.isNotEmpty &&
          _tasks[summaries.last].level >= task.level) {
        _descendantEnds[summaries.removeLast()] = i;
      }
      if (task.summary) summaries.add(i);
    }
    resourceOptions = List<String>.unmodifiable(resources.toList()..sort());
    criticalCount = _tasks.where((task) => task.critical).length;
    summaryCount = _tasks.where((task) => task.summary).length;
    milestoneCount = _tasks.where((task) => task.milestone).length;
    progress = project.progress;
    start = _tasks.isEmpty ? DateTime(2000) : project.start;
    finish = _tasks.isEmpty ? start : project.finish;
  }

  final List<ProjectTask> _tasks;
  final _resources = <Set<String>>[];
  final _searchText = <String>[];
  final _columnValues = <Map<TaskColumn, String>>[];
  final _predecessors = <Set<int>>[];
  late final List<int> _descendantEnds;
  late final List<String> resourceOptions;
  late final int criticalCount, summaryCount, milestoneCount, progress;
  late final DateTime start, finish;
  int visibleLeafCount = 0;
  ({
    String query,
    TaskFilter filter,
    String? resourceFilter,
    bool grouped,
    bool ascending,
    bool milestones,
    Set<int> collapsed,
    Map<TaskColumn, ColumnFilter> columnFilters,
  })?
  _state;
  List<ProjectTask>? _visible;

  List<ProjectTask> visibleTasks({
    String query = '',
    TaskFilter filter = TaskFilter.all,
    String? resourceFilter,
    bool grouped = true,
    bool ascending = true,
    bool milestones = true,
    Set<int> collapsed = const <int>{},
    Map<TaskColumn, ColumnFilter> columnFilters = const {},
  }) {
    final state = (
      query: query,
      filter: filter,
      resourceFilter: resourceFilter,
      grouped: grouped,
      ascending: ascending,
      milestones: milestones,
      collapsed: collapsed,
      columnFilters: columnFilters,
    );
    // Exact field equality and immutable-set identity, never a hash-only key.
    if (_state == state) return _visible!;
    final normalizedQuery = query.trim().toLowerCase();
    final matchingPrefix = List<int>.filled(_tasks.length + 1, 0);
    for (var i = 0; i < _tasks.length; i++) {
      final task = _tasks[i];
      final resources = _resources[i];
      final matches =
          (milestones || !task.milestone) &&
          (resourceFilter == null ||
              (resourceFilter.isEmpty
                  ? resources.isEmpty
                  : resources.contains(resourceFilter))) &&
          _searchText[i].contains(normalizedQuery) &&
          columnFilters.entries.every((entry) {
            final column = entry.key, condition = entry.value;
            if (!condition.isActive) return true;
            if (column == TaskColumn.resource) {
              if (condition.operator == ColumnFilterOperator.empty) {
                return resources.isEmpty;
              }
              if (condition.operator == ColumnFilterOperator.notEmpty) {
                return resources.isNotEmpty;
              }
              return resources.any(
                (value) => condition.matchesValue(column, value),
              );
            }
            if (column == TaskColumn.predecessor) {
              if (condition.operator == ColumnFilterOperator.empty) {
                return _predecessors[i].isEmpty;
              }
              if (condition.operator == ColumnFilterOperator.notEmpty) {
                return _predecessors[i].isNotEmpty;
              }
              final id = int.tryParse(condition.text.trim());
              if (id != null &&
                  condition.operator != ColumnFilterOperator.range) {
                return _predecessors[i].contains(id);
              }
            }
            return condition.matchesValue(column, _columnValues[i][column]!);
          }) &&
          switch (filter) {
            TaskFilter.all => true,
            TaskFilter.active => task.progress > 0 && task.progress < 100,
            TaskFilter.done => task.progress == 100,
            TaskFilter.pending => task.progress == 0,
            TaskFilter.critical => task.critical,
            TaskFilter.milestones => task.milestone,
          };
      matchingPrefix[i + 1] = matchingPrefix[i] + (matches ? 1 : 0);
    }

    final result = <ProjectTask>[];
    final applyCollapse = grouped;
    int? collapsedLevel;
    for (var i = 0; i < _tasks.length; i++) {
      final task = _tasks[i];
      if (collapsedLevel != null && task.level <= collapsedLevel) {
        collapsedLevel = null;
      }
      if (applyCollapse && collapsedLevel != null) continue;
      if (task.summary) {
        if (!grouped) continue;
        // Prefix counts include the summary itself and every contiguous
        // higher-level descendant, even if that descendant is collapsed.
        if (matchingPrefix[_descendantEnds[i]] > matchingPrefix[i]) {
          result.add(task);
        }
        if (applyCollapse && collapsed.contains(task.id)) {
          collapsedLevel = task.level;
        }
      } else if (matchingPrefix[i + 1] > matchingPrefix[i]) {
        result.add(task);
      }
    }
    if (!grouped) {
      result.sort(
        (a, b) =>
            ascending ? a.start.compareTo(b.start) : b.start.compareTo(a.start),
      );
    }
    visibleLeafCount = result.where((task) => !task.summary).length;
    _state = state;
    return _visible = List<ProjectTask>.unmodifiable(result);
  }
}

class WorkspaceScreen extends StatefulWidget {
  const WorkspaceScreen({
    super.key,
    required this.project,
    required this.onHome,
    required this.onPick,
    this.showWindowControls = false,
    this.themeMode = ThemeMode.system,
    this.onCycleTheme,
    this.onTaskChange,
    this.onResourceChange,
    this.onSaveDocument,
    this.onCloseWindow,
    this.hasUnsavedChanges = false,
    this.onTaskDialogChanged,
    this.writeHint,
    this.opening = false,
  });
  final Project project;
  final VoidCallback onHome, onPick;
  final bool showWindowControls, opening;
  final ThemeMode themeMode;
  final VoidCallback? onCycleTheme;
  final Future<MppSaveResult> Function(MppTaskChange)? onTaskChange;
  final Future<MppSaveResult> Function(MppResourceChange)? onResourceChange;
  final Future<String?> Function()? onSaveDocument;
  final VoidCallback? onCloseWindow;
  final bool hasUnsavedChanges;
  final ValueChanged<bool>? onTaskDialogChanged;
  final String? writeHint;
  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  LensPalette get colors => LensColors.of(context);

  final scaffoldKey = GlobalKey<ScaffoldState>();
  ProjectView view = ProjectView.table;
  final resourceViewKey = GlobalKey<ResourceViewState>();
  TaskFilter filter = TaskFilter.all;
  Set<int> collapsed = const <int>{};
  final searchController = TextEditingController();
  String query = '';
  String? resourceFilter;
  Map<TaskColumn, ColumnFilter> columnFilters = const {};
  final columnWidths = <ProjectView, Map<TaskColumn, double>>{
    for (final view in ProjectView.values) view: const {},
  };
  late TaskVisibilityCache _visibility;
  List<String> get resourceOptions => _visibility.resourceOptions;
  bool grouped = true, ascending = true, dense = false;
  bool critical = true, baseline = false, milestones = true;
  bool showResources = true, showNotes = true;
  double zoom = 1;
  ProjectTask? selected;
  bool _taskDialogOpen = false;
  bool _savingDocument = false;

  String get _readOnlyReason => widget.writeHint ?? '此项目仅供查看，原文件不会修改。';

  @override
  void initState() {
    super.initState();
    _visibility = TaskVisibilityCache(widget.project);
  }

  @override
  void didUpdateWidget(covariant WorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.project, widget.project)) {
      _visibility = TaskVisibilityCache(widget.project);
      final oldTasks = oldWidget.project.tasks;
      final updated = widget.project.tasks;
      if (widget.onTaskChange != null) {
        final byUid = {for (final task in updated) task.uid: task};
        final oldSelected = selected;
        collapsed = Set.unmodifiable([
          for (final task in oldTasks)
            if (task.uid != null && collapsed.contains(task.id))
              if (byUid[task.uid] case final current?) current.id,
        ]);
        selected = oldSelected?.uid == null ? null : byUid[oldSelected!.uid];
        if (oldSelected == null || selected != null) return;
      } else {
        collapsed = const <int>{};
        selected = null;
        resourceFilter = null;
        columnFilters = const {};
        for (final view in ProjectView.values) {
          columnWidths[view] = const {};
        }
      }
      scaffoldKey.currentState?.closeEndDrawer();
    }
  }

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
  List<ProjectTask> get visibleTasks => _visibility.visibleTasks(
    query: query,
    filter: filter,
    resourceFilter: resourceFilter,
    grouped: grouped,
    ascending: ascending,
    milestones: milestones,
    collapsed: collapsed,
    columnFilters: columnFilters,
  );

  void changeColumnFilter(TaskColumn column, ColumnFilter? value) =>
      setState(() {
        final next = {...columnFilters};
        if (value == null || !value.isActive) {
          next.remove(column);
        } else {
          next[column] = value;
        }
        columnFilters = Map.unmodifiable(next);
      });

  void changeColumnWidth(
    ProjectView target,
    TaskColumn column,
    double? value,
  ) => setState(() {
    final next = {...columnWidths[target]!};
    if (value == null) {
      next.remove(column);
    } else if (value.isFinite) {
      next[column] = value.clamp(column.minWidth, 1200).toDouble();
    }
    columnWidths[target] = Map.unmodifiable(next);
  });

  void toggle(ProjectTask task) => setState(() {
    final next = {...collapsed};
    if (!next.add(task.id)) next.remove(task.id);
    collapsed = Set<int>.unmodifiable(next);
  });
  void select(ProjectTask task) {
    setState(() => selected = task);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) scaffoldKey.currentState?.openEndDrawer();
    });
  }

  Future<void> _taskDialog(Future<void> Function() open) async {
    if (_taskDialogOpen || widget.opening || widget.onTaskChange == null) {
      return;
    }
    _taskDialogOpen = true;
    final notify = widget.onTaskDialogChanged;
    notify?.call(true);
    try {
      await open();
    } finally {
      _taskDialogOpen = false;
      notify?.call(false);
    }
  }

  Future<void> _editTask([ProjectTask? task]) => _taskDialog(() async {
    if (task != null && task.uid == null) return;
    final saved = await showTaskEditor(
      context: context,
      fileName: widget.project.name,
      project: widget.project,
      task: task,
      onSave: (change) async {
        try {
          await widget.onTaskChange!(change);
          return null;
        } on MppWriteException catch (error) {
          return error.message;
        }
      },
    );
    if (saved == true && mounted) {
      scaffoldKey.currentState?.closeEndDrawer();
      _showSaved(task == null ? '任务已新增' : '任务已更新');
    }
  });

  Future<void> _editTaskColor(ProjectTask task) => _taskDialog(() async {
    if (task.uid == null) return;
    final saved = await showTaskColorDialog(
      context: context,
      task: task,
      fileName: widget.project.name,
      onSave: (change) async {
        try {
          await widget.onTaskChange!(change);
          return null;
        } on MppWriteException catch (error) {
          return error.message;
        }
      },
    );
    if (saved == true && mounted) {
      scaffoldKey.currentState?.closeEndDrawer();
      _showSaved('任务颜色已更新');
    }
  });

  String? _deleteBlocked(ProjectTask task) {
    if (task.summary) return '不能删除汇总任务。';
    if (widget.project.tasks.any(
      (other) => other.links.any((link) => link.id == task.id),
    )) {
      return '此任务仍被后继任务引用，不能删除。';
    }
    return null;
  }

  Future<void> _deleteTask(ProjectTask task) => _taskDialog(() async {
    final uid = task.uid;
    if (uid == null || _deleteBlocked(task) != null) return;
    var saving = false;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, update) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: const Text('删除任务'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '确定删除「${task.name}」？\n\n'
                  '删除将先写入临时文件，点击顶部“保存”后才会替换原 MPP 文件。',
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, style: TextStyle(color: colors.red)),
                ],
                if (saving) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ],
            ),
            actions: [
              LensButton(
                '取消',
                onPressed: saving ? null : () => Navigator.pop(dialogContext),
              ),
              LensButton(
                saving ? '正在删除…' : '删除',
                color: colors.red,
                onPressed: saving
                    ? null
                    : () async {
                        if (saving) return;
                        update(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await widget.onTaskChange!(
                            MppTaskChange(
                              operation: MppTaskOperation.delete,
                              uid: uid,
                            ),
                          );
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (failure) {
                          if (dialogContext.mounted) {
                            update(() {
                              saving = false;
                              error = failure is MppWriteException
                                  ? failure.message
                                  : '无法确认删除结果，请重新打开项目检查。';
                            });
                          }
                        }
                      },
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && mounted) _showSaved('任务已删除');
  });

  void _showSaved(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$message，请点击顶部“保存”或按 Ctrl+S 写入原文件。')),
    );
  }

  Future<void> _saveDocument() async {
    final save = widget.onSaveDocument;
    if (save == null ||
        !widget.hasUnsavedChanges ||
        _savingDocument ||
        _taskDialogOpen ||
        widget.opening) {
      return;
    }
    setState(() => _savingDocument = true);
    String? error;
    try {
      error = await save();
    } catch (_) {
      error = '无法确认保存结果，请重新打开原文件检查。';
    }
    if (!mounted) return;
    setState(() => _savingDocument = false);
    if (error != null) {
      showInformation(context, '保存失败', error);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已保存到原文件。')));
  }

  @override
  Widget build(BuildContext context) {
    final tasks = visibleTasks;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            _saveDocument,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true):
            _saveDocument,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          key: scaffoldKey,
          endDrawer: selected == null ? null : _details(selected!),
          body: Column(
            children: [
              _applicationBar(),
              _viewTabs(),
              if (view != ProjectView.resource) _toolbar(),
              if (view == ProjectView.gantt) _projectNotice(),
              Expanded(
                child: view == ProjectView.resource
                    ? ResourceView(
                        key: resourceViewKey,
                        project: widget.project,
                        onSelectTask: select,
                        onResourceChange: widget.onResourceChange == null
                            ? null
                            : (change) async {
                                await widget.onResourceChange!(change);
                              },
                      )
                    : view == ProjectView.gantt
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
                        columnWidths: columnWidths[ProjectView.gantt]!,
                        columnFilters: columnFilters,
                        onColumnFilterChanged: changeColumnFilter,
                        onColumnWidthChanged: (column, width) =>
                            changeColumnWidth(ProjectView.gantt, column, width),
                        resourceOptions: resourceOptions,
                        resourceFilter: resourceFilter,
                        onResourceFilterChanged: (value) =>
                            setState(() => resourceFilter = value),
                      )
                    : TaskTableView(
                        tasks: tasks,
                        isEmptyProject: widget.project.tasks.isEmpty,
                        collapsed: collapsed,
                        onToggle: toggle,
                        onSelect: select,
                        selectedId: selected?.id,
                        dense: dense,
                        showResources: showResources,
                        columnWidths: columnWidths[ProjectView.table]!,
                        columnFilters: columnFilters,
                        onColumnFilterChanged: changeColumnFilter,
                        onColumnWidthChanged: (column, width) =>
                            changeColumnWidth(ProjectView.table, column, width),
                        resourceOptions: resourceOptions,
                        resourceFilter: resourceFilter,
                        onResourceFilterChanged: (value) =>
                            setState(() => resourceFilter = value),
                        showNotes: showNotes,
                        onEditColor:
                            widget.onTaskChange != null && !widget.opening
                            ? _editTaskColor
                            : null,
                      ),
              ),
              if (view != ProjectView.resource) _statusBar(tasks),
            ],
          ),
        ),
      ),
    );
  }

  Widget _applicationBar() => LayoutBuilder(
    builder: (context, constraints) => WindowDragRegion(
      enabled: widget.showWindowControls,
      child: Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            Brand(onTap: widget.onHome, compact: constraints.maxWidth < 600),
            const SizedBox(width: 16),
            Container(width: 1, height: 24, color: colors.border),
            const SizedBox(width: 16),
            if (widget.hasUnsavedChanges && widget.onSaveDocument != null) ...[
              Tooltip(
                message: '保存到原文件 (Ctrl+S)',
                child: LensButton(
                  _savingDocument ? '保存中…' : '保存',
                  icon: Icons.save_outlined,
                  primary: true,
                  onPressed: _savingDocument ? null : _saveDocument,
                ),
              ),
              const SizedBox(width: 12),
            ],
            Icon(Icons.description_outlined, size: 18, color: colors.primary),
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
            Tooltip(
              message: widget.onTaskChange == null
                  ? _readOnlyReason
                  : '修改先缓存到临时文件，点击“保存”或按 Ctrl+S 才会写入原 MPP 文件。',
              child: LensBadge(
                widget.onTaskChange == null ? '只读' : '可编辑',
                color: colors.text,
                background: colors.surfaceVariant,
              ),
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
                view == ProjectView.resource
                    ? '导出资源表'
                    : view == ProjectView.table
                    ? '导出表格'
                    : '导出',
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
            const SizedBox(width: 8),
            ThemeToggleButton(
              mode: widget.themeMode,
              onPressed: widget.onCycleTheme,
            ),
            if (widget.showWindowControls) ...[
              const SizedBox(width: 8),
              WindowControls(onClose: widget.onCloseWindow),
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
    decoration: BoxDecoration(
      color: colors.surface,
      border: Border(bottom: BorderSide(color: colors.border)),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _tab('任务表', Icons.table_chart_outlined, ProjectView.table),
          _tab('甘特图', Icons.view_timeline_outlined, ProjectView.gantt),
          _tab('资源', Icons.people_outline, ProjectView.resource),
          for (final tab in [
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
                    disabledForegroundColor: colors.muted,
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
            color: view == target ? colors.primary : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: view == target ? colors.primary : colors.text,
          ),
          const SizedBox(width: 6),
          Text(
            name,
            style: TextStyle(
              fontSize: 13,
              fontWeight: view == target ? FontWeight.w600 : FontWeight.w400,
              color: view == target ? colors.primary : colors.text,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _toolbar() => LayoutBuilder(
    builder: (context, constraints) => HorizontalBar(
      children: [
        if (widget.onTaskChange != null) ...[
          LensButton(
            '新增任务',
            icon: Icons.add_rounded,
            primary: true,
            onPressed: widget.opening ? null : () => _editTask(),
          ),
          const SizedBox(width: 8),
        ],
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
            colors.red,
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
              colors.text,
              widget.project.hasBaseline
                  ? () => setState(() => baseline = !baseline)
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          _toggle(
            '里程碑',
            milestones,
            colors.primary,
            () => setState(() => milestones = !milestones),
          ),
          const SizedBox(width: 20),
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              border: Border.all(color: colors.border),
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
              collapsed = collapsed.isEmpty
                  ? Set<int>.unmodifiable(
                      widget.project.tasks
                          .where((task) => task.summary)
                          .map((task) => task.id),
                    )
                  : const <int>{};
            }),
          ),
        ),
        for (final entry in columnFilters.entries) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: '${entry.key.label}：${entry.value.description}',
            child: LensButton(
              '${entry.key.label}筛选',
              icon: Icons.close_rounded,
              color: colors.primary,
              onPressed: () => changeColumnFilter(entry.key, null),
            ),
          ),
        ],
        if (resourceFilter != null) ...[
          const SizedBox(width: 8),
          Tooltip(
            message: '资源：${resourceFilter!.isEmpty ? '未分配' : resourceFilter!}',
            child: LensButton(
              '资源筛选',
              icon: Icons.close_rounded,
              color: colors.primary,
              onPressed: () => setState(() => resourceFilter = null),
            ),
          ),
        ],
        if (query.isNotEmpty ||
            filter != TaskFilter.all ||
            resourceFilter != null ||
            columnFilters.isNotEmpty ||
            !milestones) ...[
          const SizedBox(width: 8),
          LensButton(
            '清除筛选',
            color: colors.primary,
            quiet: true,
            icon: Icons.close_rounded,
            onPressed: () => setState(() {
              query = '';
              filter = TaskFilter.all;
              resourceFilter = null;
              columnFilters = const {};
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
      border: Border.all(color: colors.border),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        Icon(icon, size: 15, color: colors.text),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 12, color: colors.text)),
        const SizedBox(width: 6),
        Icon(Icons.expand_more_rounded, size: 14, color: colors.muted),
      ],
    ),
  );

  Widget _toggle(
    String label,
    bool value,
    Color color,
    VoidCallback? onTap,
  ) => Opacity(
    opacity: onTap == null ? .45 : 1,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: value ? color.withValues(alpha: .09) : Colors.transparent,
          border: Border.all(color: value ? Colors.transparent : colors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 28,
              height: 16,
              padding: const EdgeInsets.all(2),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: value ? color : colors.track,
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
                color: value ? color : colors.text,
                fontWeight: value ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _projectNotice() {
    final editable = widget.onTaskChange != null;
    return Container(
      height: 34,
      color: colors.warningBackground,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 14, color: colors.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${editable ? '编辑先缓存到临时文件，点击“保存”或按 Ctrl+S 才会替换原 MPP。' : '当前以只读模式查看。'}'
              '关键路径共 ${_visibility.criticalCount} 个任务。',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: colors.warningText),
            ),
          ),
          TextButton(
            onPressed: () => showInformation(
              context,
              editable ? 'MPP 原文件保存' : '只读模式',
              editable
                  ? '新增、编辑和删除任务时，修改先缓存到文档旁的临时文件；点击顶部“保存”或按 Ctrl+S 才会替换原 MPP 文件，不会自动创建备份。'
                  : _readOnlyReason,
            ),
            child: Text(
              editable ? '保存说明 ›' : '只读说明 ›',
              style: TextStyle(fontSize: 11, color: colors.warningText),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBar(List<ProjectTask> tasks) => HorizontalBar(
    height: 36,
    children: [
      Text(
        view == ProjectView.gantt
            ? '${widget.project.tasks.length} 个任务'
            : '共 ${_visibility.visibleLeafCount} 条任务记录',
        style: TextStyle(fontSize: 11, color: colors.text),
      ),
      const SizedBox(width: 16),
      Text(
        '${_visibility.summaryCount} 个阶段',
        style: TextStyle(fontSize: 11, color: colors.text),
      ),
      const SizedBox(width: 16),
      Icon(Icons.diamond_outlined, size: 12, color: colors.amber),
      const SizedBox(width: 4),
      Text(
        '${_visibility.milestoneCount} 个里程碑',
        style: TextStyle(fontSize: 11, color: colors.text),
      ),
      const SizedBox(width: 16),
      Text(
        '整体完成 ${_visibility.progress}%',
        style: TextStyle(fontSize: 11, color: colors.primary),
      ),
      const SizedBox(width: 32),
      Text(
        view == ProjectView.gantt
            ? '缩放 ${(zoom * 100).round()}% · 每周 ${(zoom * 40).round()}px'
            : widget.project.tasks.isEmpty
            ? '暂无任务日期'
            : '${dateLabel(_visibility.start)} — ${dateLabel(_visibility.finish)}',
        style: TextStyle(fontSize: 11, color: colors.muted),
      ),
      if (widget.onTaskChange == null) ...[
        const SizedBox(width: 20),
        Icon(Icons.lock_outline_rounded, size: 11, color: colors.muted),
        const SizedBox(width: 4),
        Text('只读', style: TextStyle(fontSize: 11, color: colors.muted)),
      ],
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
                Icon(Icons.article_outlined, size: 19, color: colors.primary),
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
                        LensBadge(
                          '里程碑',
                          color: colors.amber,
                          background: colors.warningBackground,
                        ),
                      if (task.critical)
                        LensBadge(
                          '关键任务',
                          color: colors.red,
                          background: colors.criticalBackground,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          task.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            height: 1.5,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '复制任务名称',
                        visualDensity: VisualDensity.compact,
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: task.name),
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('任务名称已复制')),
                          );
                        },
                        icon: const Icon(Icons.content_copy_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Text(
                        '完成进度',
                        style: TextStyle(fontSize: 12, color: colors.text),
                      ),
                      const Spacer(),
                      Text(
                        '${task.progress}%',
                        style: TextStyle(
                          color: colors.primary,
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
                  if (task.parentUid != null && !task.summary)
                    _detailRow(
                      '所属汇总任务',
                      _parentLabel(task.parentUid!),
                      Icons.folder_outlined,
                    ),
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
                  _detailColorRow(
                    '字体颜色',
                    task.fontColor,
                    Icons.format_color_text_rounded,
                  ),
                  _detailColorRow(
                    '背景颜色',
                    task.backgroundColor,
                    Icons.format_color_fill_rounded,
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
                      color: colors.background,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      task.notes.isEmpty ? '暂无备注' : task.notes,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.8,
                        color: colors.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.onTaskChange != null && task.uid != null) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Tooltip(
                    message: _deleteBlocked(task) ?? '删除任务',
                    child: LensButton(
                      '删除任务',
                      icon: Icons.delete_outline_rounded,
                      color: colors.red,
                      onPressed: widget.opening || _deleteBlocked(task) != null
                          ? null
                          : () => _deleteTask(task),
                    ),
                  ),
                  LensButton(
                    '编辑任务',
                    icon: Icons.edit_outlined,
                    primary: true,
                    onPressed: widget.opening ? null : () => _editTask(task),
                  ),
                ],
              ),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                _readOnlyReason,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: colors.muted),
              ),
            ),
        ],
      ),
    ),
  );

  String _parentLabel(int uid) {
    if (uid == 0) return '顶层（无上级）';
    final parent = widget.project.taskReferences
        .where((item) => item.uid == uid)
        .firstOrNull;
    return parent == null
        ? '未显示的汇总任务（UID $uid）'
        : '${parent.name}（ID ${parent.id}）';
  }

  Widget _detailRow(String label, String value, IconData icon) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Icon(icon, size: 16, color: colors.muted),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(fontSize: 12, color: colors.text)),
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

  Widget _detailColorRow(String label, String? hex, IconData icon) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Icon(icon, size: 16, color: colors.muted),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(fontSize: 12, color: colors.text)),
        const Spacer(),
        TaskColorSwatch(color: parseTaskColor(hex), size: 14),
        const SizedBox(width: 6),
        Text(
          hex ?? '默认',
          style: TextStyle(
            fontSize: 12,
            color: hex == null ? colors.muted : colors.ink,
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
      final isResource = view == ProjectView.resource;
      final label = isResource ? '资源表' : '任务表';
      final csv = isResource
          ? resourceCsv(
              resourceViewKey.currentState?.rows ??
                  ResourceUsage(widget.project).rows,
            )
          : projectCsv(visibleTasks);
      final bytes = Uint8List.fromList(utf8.encode(csv));
      final result = await FilePicker.saveFile(
        dialogTitle: '导出$label',
        fileName:
            '${widget.project.name.replaceFirst(RegExp(r'\.[^.]+$'), '')}-$label.csv',
        mimeType: 'text/csv',
        bytes: bytes,
      );
      if (!mounted || result == null) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$label已导出为 CSV，可使用 Excel 打开。')));
    } catch (error) {
      if (mounted) showInformation(context, '导出失败', '无法保存表格，请检查目标文件夹权限后重试。');
    }
  }
}
