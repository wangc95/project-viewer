import 'project.dart';

enum TaskColumn {
  id,
  mode,
  name,
  duration,
  start,
  finish,
  predecessor,
  resource,
  progress,
  notes,
}

extension TaskColumnDefinition on TaskColumn {
  String get label => switch (this) {
    TaskColumn.id => 'ID',
    TaskColumn.mode => '模式',
    TaskColumn.name => '任务名称',
    TaskColumn.duration => '工期',
    TaskColumn.start => '开始日期',
    TaskColumn.finish => '完成日期',
    TaskColumn.predecessor => '前置任务',
    TaskColumn.resource => '资源名称',
    TaskColumn.progress => '完成百分比',
    TaskColumn.notes => '备注',
  };

  String get ganttLabel => switch (this) {
    TaskColumn.start => '开始',
    TaskColumn.finish => '完成',
    TaskColumn.predecessor => '前置',
    TaskColumn.resource => '资源',
    _ => label,
  };

  double defaultWidth({bool gantt = false}) => switch (this) {
    TaskColumn.id => gantt ? 48 : 48,
    TaskColumn.mode => 64,
    TaskColumn.name => gantt ? 219 : 250,
    TaskColumn.duration => gantt ? 66 : 66,
    TaskColumn.start || TaskColumn.finish => gantt ? 92 : 100,
    TaskColumn.predecessor => gantt ? 84 : 90,
    TaskColumn.resource => gantt ? 110 : 140,
    TaskColumn.progress => 120,
    TaskColumn.notes => 178,
  };

  double get minWidth => switch (this) {
    TaskColumn.name => 150,
    TaskColumn.start || TaskColumn.finish => 90,
    TaskColumn.progress => 100,
    TaskColumn.resource => 90,
    TaskColumn.notes => 90,
    _ => 48,
  };

  bool get isDate => this == TaskColumn.start || this == TaskColumn.finish;
  bool get isNumber => this == TaskColumn.id || this == TaskColumn.progress;

  String value(ProjectTask task) => switch (this) {
    TaskColumn.id => '${task.id}',
    TaskColumn.mode =>
      task.summary
          ? '汇总任务'
          : task.milestone
          ? '里程碑'
          : '普通任务',
    TaskColumn.name => task.name,
    TaskColumn.duration => task.duration,
    TaskColumn.start => columnDate(task.start),
    TaskColumn.finish => columnDate(task.finish),
    TaskColumn.predecessor =>
      task.links
          .map((link) => '${link.id}${link.label == 'FS' ? '' : link.label}')
          .join(', '),
    TaskColumn.resource => task.resource,
    TaskColumn.progress => '${task.progress}',
    TaskColumn.notes => task.notes,
  };
}

String columnDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

enum ColumnFilterOperator { contains, equals, empty, notEmpty, range }

class ColumnFilter {
  const ColumnFilter({
    this.operator = ColumnFilterOperator.contains,
    this.text = '',
    this.lower = '',
    this.upper = '',
  });
  final ColumnFilterOperator operator;
  final String text, lower, upper;

  bool get isActive => switch (operator) {
    ColumnFilterOperator.empty || ColumnFilterOperator.notEmpty => true,
    ColumnFilterOperator.range =>
      lower.trim().isNotEmpty || upper.trim().isNotEmpty,
    _ => text.trim().isNotEmpty,
  };

  String get description => switch (operator) {
    ColumnFilterOperator.contains => '包含 ${text.trim()}',
    ColumnFilterOperator.equals => '等于 ${text.trim()}',
    ColumnFilterOperator.empty => '为空',
    ColumnFilterOperator.notEmpty => '非空',
    ColumnFilterOperator.range =>
      '${lower.trim().isEmpty ? '不限' : lower.trim()} — ${upper.trim().isEmpty ? '不限' : upper.trim()}',
  };

  bool matches(TaskColumn column, ProjectTask task) {
    if (!isActive) return true;
    if (column == TaskColumn.resource) {
      final resources = task.resourceNames;
      if (operator == ColumnFilterOperator.empty) return resources.isEmpty;
      if (operator == ColumnFilterOperator.notEmpty) {
        return resources.isNotEmpty;
      }
      return resources.any((resource) => matchesValue(column, resource));
    }
    if (column == TaskColumn.predecessor) {
      final links = task.links;
      if (operator == ColumnFilterOperator.empty) return links.isEmpty;
      if (operator == ColumnFilterOperator.notEmpty) return links.isNotEmpty;
      final id = int.tryParse(text.trim());
      if (id != null && operator != ColumnFilterOperator.range) {
        return links.any((link) => link.id == id);
      }
    }
    return matchesValue(column, column.value(task));
  }

  bool matchesValue(TaskColumn column, String value) {
    final normalized = value.trim().toLowerCase();
    final needle = text.trim().toLowerCase();
    return switch (operator) {
      ColumnFilterOperator.empty => normalized.isEmpty,
      ColumnFilterOperator.notEmpty => normalized.isNotEmpty,
      ColumnFilterOperator.contains => normalized.contains(needle),
      ColumnFilterOperator.equals =>
        column.isNumber
            ? num.tryParse(normalized) != null &&
                  num.tryParse(normalized) == num.tryParse(needle)
            : normalized == needle,
      ColumnFilterOperator.range => _inRange(column, value),
    };
  }

  bool _inRange(TaskColumn column, String value) {
    if (column.isDate) {
      final date = parseColumnDate(value);
      final from = lower.trim().isEmpty ? null : parseColumnDate(lower.trim());
      final to = upper.trim().isEmpty ? null : parseColumnDate(upper.trim());
      return date != null &&
          (lower.trim().isEmpty || from != null && !date.isBefore(from)) &&
          (upper.trim().isEmpty || to != null && !date.isAfter(to));
    }
    final number = num.tryParse(value);
    final from = lower.trim().isEmpty ? null : num.tryParse(lower.trim());
    final to = upper.trim().isEmpty ? null : num.tryParse(upper.trim());
    return number != null &&
        (lower.trim().isEmpty || from != null && number >= from) &&
        (upper.trim().isEmpty || to != null && number <= to);
  }

  @override
  bool operator ==(Object other) =>
      other is ColumnFilter &&
      other.operator == operator &&
      other.text == text &&
      other.lower == lower &&
      other.upper == upper;
  @override
  int get hashCode => Object.hash(operator, text, lower, upper);
}

DateTime? parseColumnDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final date = DateTime.tryParse(value);
  return date != null && columnDate(date) == value ? date : null;
}
