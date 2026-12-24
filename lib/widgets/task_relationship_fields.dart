import 'package:material_ui/material_ui.dart';

import '../models/mpp_task_change.dart';
import '../models/project.dart';
import 'design_system.dart';

/// All picker values are MPP UIDs; display IDs are labels and search terms only.
class TaskRelationshipOptions {
  TaskRelationshipOptions(Project project)
    : _visible = project.tasks,
      _tasks = {
        for (final task in project.taskReferences)
          if (task.uid > 0)
            task.uid: (
              uid: task.uid,
              id: task.id,
              name: task.name,
              parentUid: task.parentUid,
              summary: task.summary,
            ),
      },
      _resources = {
        for (final resource in project.resources) resource.uid: resource,
      } {
    for (final task in _visible) {
      if (task.uid case final uid? when uid > 0) {
        _tasks.putIfAbsent(
          uid,
          () => (
            uid: uid,
            id: task.id,
            name: task.name,
            parentUid: task.parentUid,
            summary: task.summary,
          ),
        );
      }
    }
    for (final task in _tasks.values) {
      if (task.parentUid case final parent? when parent > 0) {
        _childCounts.update(parent, (count) => count + 1, ifAbsent: () => 1);
      }
    }
  }

  final List<ProjectTask> _visible;
  final Map<int, _TaskRef> _tasks;
  final Map<int, ProjectResource> _resources;
  final _childCounts = <int, int>{};

  int? parentOf(int? uid) => _tasks[uid]?.parentUid;
  bool isSummary(int? uid) =>
      _tasks[uid]?.summary == true || _childCounts.containsKey(uid);

  String? soleChildParent(int? uid) {
    final parent = parentOf(uid);
    return parent != null &&
            _tasks.containsKey(parent) &&
            _childCounts[parent] == 1
        ? taskLabel(parent)
        : null;
  }

  String parentLabel(int? uid) => switch (uid) {
    null => '原父级未提供',
    0 => '顶层（无父级）',
    _ => taskLabel(uid),
  };

  String taskLabel(int uid) => switch (_tasks[uid]) {
    final task? => '${task.name}（ID ${task.id} · UID $uid）',
    null => '未显示的任务（UID $uid）',
  };

  String resourceLabel(MppResourceChoice choice) => switch (choice.uid) {
    final uid? => switch (_resources[uid]) {
      final resource? => '${resource.name}（ID ${resource.id} · UID $uid）',
      null => '未显示的资源（UID $uid）',
    },
    null => '${choice.name}（新建）',
  };

  Iterable<_TaskRef> _ancestors(int uid) sync* {
    final seen = {uid};
    var parent = _tasks[uid]?.parentUid;
    while (parent != null && seen.add(parent)) {
      final task = _tasks[parent];
      if (task == null) break;
      yield task;
      parent = task.parentUid;
    }
  }

  _PickerItem<int> _taskItem(int uid, {String? title}) => _PickerItem(
    uid,
    title ?? taskLabel(uid),
    path: () =>
        _ancestors(uid).map((task) => task.name).toList().reversed.join(' / '),
  );

  Future<int?> chooseParent(
    BuildContext context, {
    required int? taskUid,
    required int? currentParent,
    required int? originalParent,
  }) {
    final items = [
      _taskItem(0, title: parentLabel(0)),
      for (final task in _tasks.values)
        if (isSummary(task.uid) &&
            task.uid != taskUid &&
            (taskUid == null ||
                !_ancestors(task.uid).any((t) => t.uid == taskUid)))
          _taskItem(task.uid),
    ];
    if (originalParent != null &&
        !items.any((item) => item.value == originalParent)) {
      items.insert(1, _taskItem(originalParent));
    }
    return _chooseTask(
      context,
      title: '选择父级汇总任务',
      items: items,
      selectedUid: currentParent,
    );
  }

  Future<int?> chooseExistingChild(BuildContext context, int? selectedUid) {
    final parents = {for (final task in _tasks.values) task.parentUid};
    return _chooseTask(
      context,
      title: '选择现有子任务',
      items: [
        for (final task in _visible)
          if (task.uid case final uid?
              when uid > 0 &&
                  !task.summary &&
                  !parents.contains(uid) &&
                  !task.finish.isBefore(task.start))
            _taskItem(uid),
      ],
      selectedUid: selectedUid,
    );
  }

  Future<int?> _chooseTask(
    BuildContext context, {
    required String title,
    required List<_PickerItem<int>> items,
    required int? selectedUid,
  }) => _showPicker<int, int>(
    context,
    title: title,
    searchLabel: _taskSearch,
    items: (query) => items.where((item) => item.matches(query)).toList(),
    row: (context, item, _) => ListTile(
      title: _rowTitle(item.title),
      subtitle: _rowSubtitle(item.path?.call()),
      selected: item.value == selectedUid,
      trailing: item.value == selectedUid ? const Icon(Icons.check) : null,
      onTap: () => Navigator.pop(context, item.value),
    ),
  );

  Future<List<MppResourceChoice>?> chooseResources(
    BuildContext context, {
    required List<MppResourceChoice> selected,
    required Set<int> originalUids,
  }) {
    Object key(MppResourceChoice choice) =>
        choice.uid ?? choice.name!.toLowerCase();
    _PickerItem<MppResourceChoice> item(MppResourceChoice choice) =>
        _PickerItem(
          choice,
          choice.name == null ? resourceLabel(choice) : '新建并分配「${choice.name}」',
        );
    final draft = {for (final choice in selected) key(choice): choice};
    final projectNames = {
      for (final resource in _resources.values)
        resource.name.trim().toLowerCase(),
    };
    final known = [
      for (final uid in originalUids)
        if (!_resources.containsKey(uid)) item(MppResourceChoice.existing(uid)),
      for (final resource in _resources.values)
        if (resource.name.trim().isNotEmpty)
          item(MppResourceChoice.existing(resource.uid)),
    ];
    return _showPicker<List<MppResourceChoice>, MppResourceChoice>(
      context,
      title: '选择分配资源',
      searchLabel: '搜索资源或输入新资源名称',
      items: (query) => [
        if (query.isNotEmpty &&
            !projectNames.contains(query.toLowerCase()) &&
            !draft.containsKey(query.toLowerCase()))
          item(MppResourceChoice.newResource(query)),
        for (final choice in draft.values)
          if (choice.name != null && item(choice).matches(query)) item(choice),
        ...known.where((item) => item.matches(query)),
      ],
      row: (context, item, update) => CheckboxListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        controlAffinity: ListTileControlAffinity.leading,
        title: _rowTitle(item.title),
        subtitle: item.value.name == null ? null : const Text('仅分配给当前任务'),
        value: draft.containsKey(key(item.value)),
        onChanged: (checked) => update(() {
          if (checked == true) {
            draft[key(item.value)] = item.value;
          } else {
            draft.remove(key(item.value));
          }
        }),
      ),
      selection: () => List.unmodifiable(draft.values),
    );
  }

  Future<List<MppPredecessorChoice>?> choosePredecessors(
    BuildContext context, {
    required int? taskUid,
    required Map<int, TaskDependency> originals,
    required List<MppPredecessorChoice> selected,
  }) {
    final draft = {for (final choice in selected) choice.uid: choice};
    final items = [
      for (final uid in {...originals.keys, ...draft.keys})
        if (!_tasks.containsKey(uid) || uid == taskUid) _taskItem(uid),
      for (final uid in _tasks.keys)
        if (uid != taskUid) _taskItem(uid),
    ];
    return _showPicker<List<MppPredecessorChoice>, int>(
      context,
      title: '选择前置任务',
      searchLabel: _taskSearch,
      items: (query) => items.where((item) => item.matches(query)).toList(),
      row: (context, item, update) {
        final uid = item.value;
        final choice = draft[uid];
        final original = originals[uid];
        final details = _PredecessorDetails.fromChoice(choice, original);
        return Row(
          key: ValueKey(uid),
          children: [
            Expanded(
              child: CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                controlAffinity: ListTileControlAffinity.leading,
                title: _rowTitle(item.title),
                subtitle: _rowSubtitle(
                  choice == null ? item.path?.call() : details.label,
                ),
                value: choice != null,
                onChanged: (checked) => update(() {
                  if (checked == true) {
                    draft[uid] = _PredecessorDetails.fromChoice(
                      null,
                      original,
                    ).change(uid, original);
                  } else {
                    draft.remove(uid);
                  }
                }),
              ),
            ),
            if (choice != null)
              IconButton(
                tooltip: '编辑前置关系',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () async {
                  final edited = await showDialog<_PredecessorDetails>(
                    context: context,
                    barrierLabel: '关闭前置关系编辑',
                    builder: (context) =>
                        _PredecessorEditor(title: item.title, initial: details),
                  );
                  if (!context.mounted || edited == null) return;
                  update(() => draft[uid] = edited.change(uid, original));
                },
              ),
          ],
        );
      },
      selection: () => List.unmodifiable(draft.values),
    );
  }
}

typedef _TaskRef = ({
  int uid,
  int id,
  String name,
  int? parentUid,
  bool summary,
});

const _taskSearch = '搜索任务名称、路径、ID 或 UID';
const _relations = {
  'FINISH_START': '完成 → 开始（FS）',
  'START_START': '开始 → 开始（SS）',
  'FINISH_FINISH': '完成 → 完成（FF）',
  'START_FINISH': '开始 → 完成（SF）',
};
const _units = {
  'DAYS': '工作日',
  'HOURS': '工作小时',
  'MINUTES': '工作分钟',
  'WEEKS': '工作周',
  'MONTHS': '工作月',
  'ELAPSED_DAYS': '自然日',
  'ELAPSED_HOURS': '自然小时',
  'ELAPSED_MINUTES': '自然分钟',
  'ELAPSED_WEEKS': '自然周',
  'ELAPSED_MONTHS': '自然月',
  'PERCENT': '百分比',
  'ELAPSED_PERCENT': '自然时间百分比',
};

String _number(double value) =>
    value.toString().replaceFirst(RegExp(r'\.0$'), '');

class _PredecessorDetails {
  const _PredecessorDetails(this.type, this.lag, this.unit);

  factory _PredecessorDetails.fromChoice(
    MppPredecessorChoice? choice,
    TaskDependency? original,
  ) => _PredecessorDetails(
    choice?.type ?? original?.type ?? 'FINISH_START',
    choice?.lag ?? original?.lagValue ?? original?.lagDays ?? 0,
    choice?.lagUnit ?? original?.lagUnit ?? 'DAYS',
  );

  final String type, unit;
  final double lag;

  String get label =>
      '${_relations[type] ?? type} · ${_number(lag)} ${_units[unit] ?? unit}';

  MppPredecessorChoice change(int uid, TaskDependency? original) {
    final before = _PredecessorDetails.fromChoice(null, original);
    final changedLag =
        original == null || before.lag != lag || before.unit != unit;
    return MppPredecessorChoice(
      uid: uid,
      type: original == null || before.type != type ? type : null,
      lag: changedLag ? lag : null,
      lagUnit: changedLag ? unit : null,
    );
  }
}

class _PredecessorEditor extends StatefulWidget {
  const _PredecessorEditor({required this.title, required this.initial});

  final String title;
  final _PredecessorDetails initial;

  @override
  State<_PredecessorEditor> createState() => _PredecessorEditorState();
}

class _PredecessorEditorState extends State<_PredecessorEditor> {
  late String _type = widget.initial.type, _unit = widget.initial.unit;
  late final _lag = TextEditingController(text: _number(widget.initial.lag));
  String? _error;

  @override
  void dispose() {
    _lag.dispose();
    super.dispose();
  }

  Widget _select(
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> onChanged,
  ) => DropdownButtonFormField<String>(
    decoration: lensFieldDecoration(context, label),
    initialValue: value,
    isExpanded: true,
    items: [
      for (final option in options.entries)
        DropdownMenuItem(
          value: option.key,
          child: Text(option.value, overflow: TextOverflow.ellipsis),
        ),
      if (!options.containsKey(value))
        DropdownMenuItem(
          value: value,
          child: Text(value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (selection) {
      if (selection != null) setState(() => onChanged(selection));
    },
  );

  void _toggleSign() {
    final text = _lag.text.trim();
    final next = text.startsWith('-')
        ? text.substring(1)
        : '-${text.replaceFirst(RegExp(r'^\+'), '')}';
    _lag.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    if (_error != null) setState(() => _error = null);
  }

  void _apply() {
    final lag = double.tryParse(_lag.text.trim());
    if (lag == null || !lag.isFinite) {
      setState(() => _error = '请输入有效的数字。');
      return;
    }
    if (!_units.containsKey(_unit) && lag != widget.initial.lag) {
      setState(() => _error = '修改此数值前请选择受支持的时间单位。');
      return;
    }
    Navigator.pop(context, _PredecessorDetails(_type, lag, _unit));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.all(16),
    titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
    contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
    actionsPadding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
    title: const Text(
      '编辑前置关系',
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
    content: SizedBox(
      width: 340,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _rowTitle(widget.title),
          _select('关系类型', _type, _relations, (value) => _type = value),
          TextField(
            controller: _lag,
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
              decimal: true,
            ),
            decoration: lensFieldDecoration(
              context,
              '提前／滞后量',
              hint: '负数为提前，正数为滞后',
              suffixIcon: IconButton(
                tooltip: '切换提前或滞后',
                onPressed: _toggleSign,
                icon: const Icon(Icons.exposure, size: 18),
              ),
            ).copyWith(errorText: _error),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          _select('时间单位', _unit, _units, (value) => _unit = value),
        ],
      ),
    ),
    actions: [
      LensButton('取消', onPressed: () => Navigator.pop(context)),
      LensButton('应用关系', primary: true, onPressed: _apply),
    ],
  );
}

class TaskRelationshipField extends StatelessWidget {
  const TaskRelationshipField({
    super.key,
    required this.label,
    required this.value,
    this.onPressed,
  });

  final String label, value;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final enabled = onPressed != null;
    // Styled as a text field rather than a button so pickers line up with the
    // inputs above them; the label uses the same size as a floated field label.
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        letterSpacing: .1,
                        color: colors.text,
                      ),
                    ),
                    Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: enabled ? colors.ink : colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (onPressed != null)
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.muted,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PickerItem<T> {
  const _PickerItem(this.value, this.title, {this.path});

  final T value;
  final String title;
  final String Function()? path;

  bool matches(String query) {
    if (query.isEmpty) return true;
    final term = query.toLowerCase();
    return title.toLowerCase().contains(term) ||
        (path?.call().toLowerCase().contains(term) ?? false);
  }
}

Widget _rowTitle(String title) =>
    Text(title, maxLines: 2, overflow: TextOverflow.ellipsis);
Widget? _rowSubtitle(String? subtitle) => subtitle == null || subtitle.isEmpty
    ? null
    : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis);

Future<T?> _showPicker<T, V>(
  BuildContext context, {
  required String title,
  required String searchLabel,
  required List<_PickerItem<V>> Function(String) items,
  required Widget Function(BuildContext, _PickerItem<V>, StateSetter) row,
  T Function()? selection,
}) {
  var query = '';
  return showDialog<T>(
    context: context,
    barrierLabel: '关闭$title',
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final matches = items(query);
        return AlertDialog(
          insetPadding: const EdgeInsets.all(16),
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          actionsPadding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
          title: Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 440,
            height: 380,
            child: Column(
              children: [
                TextField(
                  decoration: lensFieldDecoration(
                    context,
                    searchLabel,
                    prefixIcon: const Icon(Icons.search, size: 18),
                  ),
                  onChanged: (value) => update(() => query = value.trim()),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: matches.isEmpty
                      ? const Center(child: Text('没有匹配的结果'))
                      : ListView.builder(
                          key: ValueKey(query),
                          itemCount: matches.length,
                          itemBuilder: (context, index) =>
                              row(context, matches[index], update),
                        ),
                ),
              ],
            ),
          ),
          actions: [
            LensButton('取消', onPressed: () => Navigator.pop(context)),
            if (selection != null)
              LensButton(
                '应用选择',
                primary: true,
                onPressed: () => Navigator.pop(context, selection()),
              ),
          ],
        );
      },
    ),
  );
}
