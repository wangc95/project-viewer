import 'package:material_ui/material_ui.dart';

import '../models/mpp_task_change.dart';
import '../models/project.dart';
import '../models/task_column.dart';
import 'design_system.dart';
import 'task_color_picker.dart';
import 'task_relationship_fields.dart';

/// Returns true after a successful write, or null if the editor is dismissed.
Future<bool?> showTaskEditor({
  required BuildContext context,
  required Future<String?> Function(MppTaskChange) onSave,
  ProjectTask? task,
  Project? project,
  required String fileName,
}) => showDialog<bool>(
  context: context,
  barrierLabel: '关闭任务编辑',
  builder: (context) => _TaskEditorDialog(
    task: task,
    project: project,
    fileName: fileName,
    onSave: onSave,
  ),
);

class _TaskEditorDialog extends StatefulWidget {
  const _TaskEditorDialog({
    required this.task,
    required this.project,
    required this.fileName,
    required this.onSave,
  });

  final ProjectTask? task;
  final Project? project;
  final String fileName;
  final Future<String?> Function(MppTaskChange) onSave;

  @override
  State<_TaskEditorDialog> createState() => _TaskEditorDialogState();
}

class _TaskEditorDialogState extends State<_TaskEditorDialog>
    implements PopEntry<bool> {
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final _progressPattern = RegExp(r'^\d+$');

  final _errorKey = GlobalKey();
  late final TextEditingController _name, _start, _finish, _progress, _notes;
  final _childName = TextEditingController();
  TaskRelationshipOptions? _options;
  late final _TaskRelationshipDraft _relations;
  final _childRelations = _TaskRelationshipDraft(null);
  MppTaskKind _kind = MppTaskKind.ordinary;
  _FirstChildMode _childMode = _FirstChildMode.create;
  int? _originalParentUid, _parentUid, _childUid;
  String? _fontColor, _backgroundColor;

  // Lock dismissal synchronously, including between the save tap and rebuild.
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(true);
  ModalRoute<dynamic>? _route;
  bool get _saving => !canPopNotifier.value;
  bool get _addingSummary =>
      widget.task == null && _kind == MppTaskKind.summary;
  bool get _isExistingSummary =>
      widget.task?.summary == true ||
      _options?.isSummary(widget.task?.uid) == true;
  bool get _isSummary => _addingSummary || _isExistingSummary;
  bool get _creatingFirstChild =>
      _addingSummary && _childMode == _FirstChildMode.create;
  String? _error;

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    final today = DateUtils.dateOnly(DateTime.now());
    _name = TextEditingController(text: task?.name ?? '');
    _start = TextEditingController(text: columnDate(task?.start ?? today));
    _finish = TextEditingController(
      text: columnDate(task?.finish ?? DateUtils.addDaysToDate(today, 1)),
    );
    _progress = TextEditingController(text: '${task?.progress ?? 0}');
    _notes = TextEditingController(text: task?.notes ?? '');
    _fontColor = task?.fontColor;
    _backgroundColor = task?.backgroundColor;
    if (widget.project case final project? when project.hasTaskOptions) {
      _options = TaskRelationshipOptions(project);
      _originalParentUid = task == null
          ? 0
          : task.parentUid ?? _options!.parentOf(task.uid);
      _parentUid = _originalParentUid;
    }
    _relations = _TaskRelationshipDraft(_options == null ? null : task);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route != route) {
      _route?.unregisterPopEntry(this);
      _route = route;
      _route?.registerPopEntry(this);
    }
  }

  @override
  void onPopInvoked(bool didPop) {}

  @override
  void onPopInvokedWithResult(bool didPop, bool? result) {}

  @override
  void dispose() {
    _route?.unregisterPopEntry(this);
    canPopNotifier.dispose();
    _name.dispose();
    _start.dispose();
    _finish.dispose();
    _progress.dispose();
    _notes.dispose();
    _childName.dispose();
    super.dispose();
  }

  DateTime? _parseDate(String value) {
    final text = value.trim();
    if (!_datePattern.hasMatch(text)) return null;
    final date = DateTime.tryParse(text);
    return date != null && date.year > 0 && columnDate(date) == text
        ? date
        : null;
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  void _showError(String error) {
    setState(() {
      canPopNotifier.value = true;
      _error = error;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _errorKey.currentContext;
      if (errorContext != null) Scrollable.ensureVisible(errorContext);
    });
  }

  Future<void> _pickDate(
    TextEditingController controller,
    String label,
    DateTime? original,
  ) async {
    if (_saving) return;
    final firstDate = DateTime(1);
    final lastDate = DateTime(9999, 12, 31);
    final initial = _parseDate(controller.text) ?? original;
    FocusScope.of(context).unfocus();
    final picked = await showDatePicker(
      context: context,
      locale: const Locale('zh', 'CN'),
      initialDate:
          initial != null &&
              initial.year >= firstDate.year &&
              initial.year <= lastDate.year
          ? initial
          : DateTime.now(),
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: '选择$label',
      cancelText: '取消',
      confirmText: '确定',
      fieldLabelText: label,
      errorFormatText: '请输入有效日期。',
      errorInvalidText: '请输入有效日期。',
      barrierLabel: '关闭日期选择',
    );
    if (!mounted || picked == null) return;
    controller.text = columnDate(picked);
    _clearError();
  }

  void _cancel() {
    if (!_saving) Navigator.pop(context);
  }

  void _updateDraft(VoidCallback update) {
    if (!mounted || _saving) return;
    setState(() {
      update();
      _error = null;
    });
  }

  Future<void> _chooseParent() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final value = await _options!.chooseParent(
      context,
      taskUid: widget.task?.uid,
      currentParent: _parentUid,
      originalParent: _originalParentUid,
    );
    if (value != null) _updateDraft(() => _parentUid = value);
  }

  Future<void> _chooseFirstChild() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final value = await _options!.chooseExistingChild(context, _childUid);
    if (value != null) _updateDraft(() => _childUid = value);
  }

  Future<void> _chooseResources(_TaskRelationshipDraft draft) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final value = await _options!.chooseResources(
      context,
      selected: draft.resources,
      originalUids: draft.originalResourceUids,
    );
    if (value != null) _updateDraft(() => draft.resources = value);
  }

  Future<void> _choosePredecessors(_TaskRelationshipDraft draft) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final value = await _options!.choosePredecessors(
      context,
      taskUid: draft.task?.uid,
      originals: draft.originalPredecessors,
      selected: draft.predecessors,
    );
    if (value != null) _updateDraft(() => draft.predecessors = value);
  }

  Future<void> _save() async {
    if (_saving) return;
    final task = widget.task;
    final name = _name.text.trim();
    if (name.isEmpty) {
      _showError('任务名称不能为空。');
      return;
    }

    final childName = _childName.text.trim();
    if (_creatingFirstChild && childName.isEmpty) {
      _showError('子任务名称不能为空。');
      return;
    }
    if (_addingSummary && !_creatingFirstChild && _childUid == null) {
      _showError('请选择现有任务作为首个子任务。');
      return;
    }

    DateTime? start, finish;
    int? progress;
    if (!_isSummary || _creatingFirstChild) {
      start = _parseDate(_start.text);
      finish = _parseDate(_finish.text);
      if (start == null || finish == null) {
        _showError('请输入有效日期，格式为 YYYY-MM-DD。');
        return;
      }
      if (finish.isBefore(start)) {
        _showError('完成日期不能早于开始日期。');
        return;
      }
      if (task != null) {
        if (DateUtils.isSameDay(start, task.start)) start = null;
        if (DateUtils.isSameDay(finish, task.finish)) finish = null;
        if (task.milestone &&
            (start != null || finish != null) &&
            !DateUtils.isSameDay(start ?? task.start, finish ?? task.finish)) {
          _showError('里程碑的开始日期和完成日期必须为同一天。');
          return;
        }
      }
      final input = _progress.text.trim();
      progress = _progressPattern.hasMatch(input)
          ? int.tryParse(input, radix: 10)
          : null;
      if (progress == null || progress < 0 || progress > 100) {
        _showError('完成百分比必须是 0 到 100 之间的整数。');
        return;
      }
      if (progress == task?.progress) progress = null;
    }

    final change = MppTaskChange(
      operation: task == null ? MppTaskOperation.add : MppTaskOperation.edit,
      uid: task?.uid,
      kind: task == null && _options != null ? _kind : null,
      parentUid: _addingSummary
          ? 0
          : _parentUid != _originalParentUid
          ? _parentUid
          : null,
      name: _name.text == task?.name || name == task?.name ? null : name,
      start: _isSummary ? null : start,
      finish: _isSummary ? null : finish,
      progress: _isSummary ? null : progress,
      notes: _notes.text == (task?.notes ?? '') ? null : _notes.text,
      fontColor: _fontColor == task?.fontColor ? null : (_fontColor ?? ''),
      backgroundColor: _backgroundColor == task?.backgroundColor
          ? null
          : (_backgroundColor ?? ''),
      resources: _relations.changedResources,
      predecessors: _relations.changedPredecessors,
      childUid: _addingSummary && !_creatingFirstChild ? _childUid : null,
      child: _creatingFirstChild
          ? MppTaskChange(
              operation: MppTaskOperation.add,
              name: childName,
              start: start,
              finish: finish,
              progress: progress,
              resources: _childRelations.changedResources,
              predecessors: _childRelations.changedPredecessors,
            )
          : null,
    );
    if (!change.hasChanges) {
      _showError('没有需要保存的更改。');
      return;
    }
    if (task != null && change.uid == null) {
      _showError('此任务不能编辑。');
      return;
    }

    setState(() {
      canPopNotifier.value = false;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    String? error;
    try {
      error = await widget.onSave(change);
    } catch (_) {
      error = '无法保存任务，请重试。';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
    } else {
      _showError(error);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    Widget? suffixIcon,
    TextInputType keyboardType = TextInputType.text,
    int minLines = 1,
    int maxLines = 1,
  }) => TextField(
    controller: controller,
    enabled: !_saving,
    keyboardType: keyboardType,
    minLines: minLines,
    maxLines: maxLines,
    decoration: lensFieldDecoration(
      context,
      label,
      hint: hint,
      suffixIcon: suffixIcon,
      alignLabelWithHint: minLines > 1,
    ),
    onChanged: (_) => _clearError(),
  );

  Widget _dateField(
    TextEditingController controller,
    String label,
    DateTime? original,
  ) => _field(
    controller,
    label,
    hint: 'YYYY-MM-DD',
    keyboardType: TextInputType.datetime,
    suffixIcon: IconButton(
      tooltip: '选择$label',
      onPressed: _saving ? null : () => _pickDate(controller, label, original),
      icon: const Icon(Icons.calendar_month_outlined, size: 18),
    ),
  );

  List<Widget> _scheduleFields({String prefix = ''}) => [
    _dateField(_start, '$prefix${TaskColumn.start.label}', widget.task?.start),
    _dateField(
      _finish,
      '$prefix${TaskColumn.finish.label}',
      widget.task?.finish,
    ),
    _field(
      _progress,
      '$prefix${TaskColumn.progress.label}',
      hint: '0–100',
      keyboardType: TextInputType.number,
    ),
  ];

  Widget _choiceField<T>(
    String label,
    T selected,
    Map<T, String> choices,
    ValueChanged<T> onChanged,
  ) => DropdownButtonFormField<T>(
    decoration: lensFieldDecoration(context, label),
    initialValue: selected,
    isExpanded: true,
    items: [
      for (final choice in choices.entries)
        DropdownMenuItem(value: choice.key, child: Text(choice.value)),
    ],
    onChanged: _saving
        ? null
        : (value) {
            if (value != null) _updateDraft(() => onChanged(value));
          },
  );

  String _selectionLabel<T>(List<T> list, String Function(T) label) {
    if (list.isEmpty) return '未选择';
    if (list.length == 1) return label(list.single);
    return '已选 ${list.length} 项：${list.take(2).map(label).join('、')}';
  }

  List<Widget> _relationshipFields(
    TaskRelationshipOptions options,
    _TaskRelationshipDraft draft, {
    String prefix = '',
  }) => [
    TaskRelationshipField(
      label: '$prefix分配资源',
      value: draft.canChangeResources
          ? _selectionLabel(draft.resources, options.resourceLabel)
          : '原资源缺少 UID，保留现有分配。',
      onPressed: _saving || !draft.canChangeResources
          ? null
          : () => _chooseResources(draft),
    ),
    TaskRelationshipField(
      label: '$prefix前置任务',
      value: draft.canChangePredecessors
          ? _selectionLabel(
              draft.predecessors,
              (item) => options.taskLabel(item.uid),
            )
          : '原前置任务无法按 UID 识别，保留现有关系。',
      onPressed: _saving || !draft.canChangePredecessors
          ? null
          : () => _choosePredecessors(draft),
    ),
  ];

  /// Group heading for related fields. Fixed rows get breathing room above
  /// them so stacked fields do not read as one continuous block.
  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 2),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: .4,
        color: LensColors.of(context).muted,
      ),
    ),
  );

  /// Informational or error line. Boxed so it is not mistaken for a field
  /// label, and colored from the palette to stay legible in both themes.
  Widget _notice(String message, Color color, Color background, {Key? key}) =>
      Semantics(
        key: key,
        liveRegion: key != null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: .28)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Icon(Icons.info_outline_rounded, size: 15, color: color),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(fontSize: 11, height: 1.6, color: color),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final options = _options;
    final colors = LensColors.of(context);
    final formerParent = _addingSummary && !_creatingFirstChild
        ? options?.soleChildParent(_childUid)
        : task != null && !_isSummary && _parentUid != _originalParentUid
        ? options?.soleChildParent(task.uid)
        : null;
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      actionsPadding: const EdgeInsets.fromLTRB(24, 10, 24, 16),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(
            task == null ? '新建任务' : '编辑任务',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          Text(
            '修改将缓存到文档旁的临时文件，点击顶栏“保存”后才会替换「${widget.fileName}」。',
            style: TextStyle(fontSize: 11, height: 1.5, color: colors.muted),
          ),
        ],
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            if (task == null && options == null)
              const Text('新任务将作为顶层普通任务添加。')
            else if (task == null)
              _choiceField('任务类型', _kind, const {
                MppTaskKind.ordinary: '普通任务',
                MppTaskKind.summary: '汇总任务',
              }, (value) => _kind = value)
            else if (_isExistingSummary)
              Text(options == null ? '汇总任务只能编辑名称和备注。' : '汇总任务的日期和完成百分比由子任务计算。')
            else if (task.milestone)
              const Text('里程碑的开始日期和完成日期应为同一天。'),
            _field(_name, TaskColumn.name.label),
            if (!_isSummary) ..._scheduleFields(),
            _field(
              _notes,
              TaskColumn.notes.label,
              minLines: 3,
              maxLines: 5,
              keyboardType: TextInputType.multiline,
            ),
            _section('样式颜色'),
            TaskColorField(
              label: '字体颜色',
              kind: TaskColorKind.font,
              value: _fontColor,
              presets: taskFontColorPresets,
              enabled: !_saving,
              onChanged: (value) => _updateDraft(() => _fontColor = value),
            ),
            TaskColorField(
              label: '背景颜色',
              kind: TaskColorKind.background,
              value: _backgroundColor,
              presets: taskBackgroundColorPresets,
              enabled: !_saving,
              onChanged: (value) =>
                  _updateDraft(() => _backgroundColor = value),
            ),
            if (options != null) ...[
              _section('层级与分配'),
              if (!_isSummary || _addingSummary)
                TaskRelationshipField(
                  label: '父级任务',
                  value: options.parentLabel(_addingSummary ? 0 : _parentUid),
                  onPressed: _saving || _addingSummary ? null : _chooseParent,
                ),
              ..._relationshipFields(options, _relations),
              if (_addingSummary) ...[
                _section('首个子任务'),
                _choiceField('创建方式', _childMode, const {
                  _FirstChildMode.create: '新建普通任务',
                  _FirstChildMode.existing: '选择现有普通任务',
                }, (value) => _childMode = value),
                if (_creatingFirstChild) ...[
                  _field(_childName, '子任务名称'),
                  ..._scheduleFields(prefix: '子任务'),
                  ..._relationshipFields(
                    options,
                    _childRelations,
                    prefix: '子任务',
                  ),
                ] else
                  TaskRelationshipField(
                    label: '现有子任务',
                    value: _childUid == null
                        ? '未选择'
                        : options.taskLabel(_childUid!),
                    onPressed: _saving ? null : _chooseFirstChild,
                  ),
              ],
              if (formerParent != null)
                _notice(
                  '移走最后一个子任务后，原父级「$formerParent」可能变为普通任务。',
                  colors.warningText,
                  colors.warningBackground,
                ),
              if (_isSummary)
                _notice(
                  '如果当前文件不支持汇总任务的资源或前置关系，保存时将提示。',
                  colors.text,
                  colors.surfaceVariant,
                ),
            ],
            if (_error case final error?)
              _notice(
                error,
                colors.red,
                colors.criticalBackground,
                key: _errorKey,
              ),
          ],
        ),
      ),
      actions: [
        if (_saving)
          const Padding(
            padding: EdgeInsets.only(right: 8, bottom: 8),
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '正在保存任务',
              ),
            ),
          ),
        LensButton('取消', onPressed: _saving ? null : _cancel),
        LensButton(
          _saving ? '保存中…' : '保存',
          primary: true,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}

enum _FirstChildMode { create, existing }

class _TaskRelationshipDraft {
  _TaskRelationshipDraft(this.task) {
    final resourceUids = task?.resourceUids ?? const <int>[];
    final knownResources = resourceUids.where((uid) => uid > 0).toSet();
    final links = task?.dependencies ?? const <TaskDependency>[];
    canChangeResources =
        knownResources.length == resourceUids.length &&
        (knownResources.isNotEmpty || (task?.resource.trim().isEmpty ?? true));
    originalPredecessors = {
      for (final link in links)
        if (link.uid case final uid? when uid > 0) uid: link,
    };
    canChangePredecessors =
        originalPredecessors.length == links.length &&
        (links.isNotEmpty || (task?.predecessor.trim().isEmpty ?? true));
    resources = [
      for (final uid in knownResources) MppResourceChoice.existing(uid),
    ];
    predecessors = [
      for (final uid in originalPredecessors.keys)
        MppPredecessorChoice(uid: uid),
    ];
    originalResourceUids = knownResources;
  }

  final ProjectTask? task;
  late final bool canChangeResources, canChangePredecessors;
  late final Set<int> originalResourceUids;
  late final Map<int, TaskDependency> originalPredecessors;
  late List<MppResourceChoice> resources;
  late List<MppPredecessorChoice> predecessors;

  List<MppResourceChoice>? get changedResources =>
      !canChangeResources ||
          resources.length == originalResourceUids.length &&
              resources.every((item) => originalResourceUids.contains(item.uid))
      ? null
      : resources;

  List<MppPredecessorChoice>? get changedPredecessors =>
      !canChangePredecessors ||
          predecessors.length == originalPredecessors.length &&
              predecessors.every(
                (item) =>
                    originalPredecessors.containsKey(item.uid) &&
                    item.type == null &&
                    item.lag == null &&
                    item.lagUnit == null,
              )
      ? null
      : predecessors;
}
