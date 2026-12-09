import 'dart:convert';

import 'package:xml/xml.dart';

class ProjectTask {
  const ProjectTask({
    required this.id,
    required this.name,
    required this.start,
    required this.finish,
    this.uid,
    this.progress = 0,
    this.level = 1,
    this.summary = false,
    this.milestone = false,
    this.critical = false,
    this.resource = '',
    this.predecessor = '',
    this.notes = '',
    this.durationDays,
    this.baselineStart,
    this.baselineFinish,
    this.dependencies = const [],
    this.parentUid,
    this.resourceUids = const [],
  });
  final int id;
  final int? uid, parentUid;
  final List<int> resourceUids;
  final String name;
  final DateTime start, finish;
  final int progress, level;
  final bool summary, milestone, critical;
  final String resource, predecessor, notes;
  final double? durationDays;
  final DateTime? baselineStart, baselineFinish;
  final List<TaskDependency> dependencies;
  List<String> get resourceNames => resource
      .split('、')
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toSet()
      .toList();
  bool get hasBaseline => baselineStart != null && baselineFinish != null;
  String get duration {
    if (milestone) return '0 天';
    if (durationDays case final double days) {
      return '${days == days.roundToDouble() ? days.toInt() : days.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '')} 天';
    }
    return '${((finish.difference(start).inDays + 1) / 7).ceil()} 周';
  }

  List<TaskDependency> get links => dependencies.isNotEmpty
      ? dependencies
      : predecessor
            .split(',')
            .map((id) => int.tryParse(id.trim()))
            .whereType<int>()
            .map((id) => TaskDependency(id: id))
            .toList();
}

class TaskDependency {
  const TaskDependency({
    required this.id,
    this.type = 'FINISH_START',
    this.lagDays = 0,
    this.uid,
    this.lagValue,
    this.lagUnit,
  });
  final int id;
  final int? uid;
  final String type;
  final double lagDays;
  final double? lagValue;
  final String? lagUnit;
  String get label => switch (type) {
    'START_START' => 'SS',
    'FINISH_FINISH' => 'FF',
    'START_FINISH' => 'SF',
    _ => 'FS',
  };
}

class ProjectResource {
  const ProjectResource({
    required this.uid,
    required this.id,
    required this.name,
  });

  final int uid, id;
  final String name;
}

/// A task that can be referenced even when it has no displayable date range.
class ProjectTaskReference {
  const ProjectTaskReference({
    required this.uid,
    required this.id,
    required this.name,
    required this.parentUid,
    required this.summary,
  });

  final int uid, id, parentUid;
  final String name;
  final bool summary;
}

class Project {
  const Project({
    required this.name,
    required this.tasks,
    this.isDemo = false,
    this.sourceFormat = 'XML',
    this.skippedTasks = 0,
    this.mppFileType,
    this.resources = const [],
    this.taskReferences = const [],
    this.hasTaskOptions = false,
  });
  final String name;
  final List<ProjectTask> tasks;
  final List<ProjectResource> resources;
  final List<ProjectTaskReference> taskReferences;
  final bool isDemo, hasTaskOptions;
  final String sourceFormat;
  final int skippedTasks;
  final int? mppFileType;
  bool get hasBaseline => isDemo || tasks.any((task) => task.hasBaseline);
  DateTime get start =>
      tasks.map((t) => t.start).reduce((a, b) => a.isBefore(b) ? a : b);
  DateTime get finish =>
      tasks.map((t) => t.finish).reduce((a, b) => a.isAfter(b) ? a : b);
  List<ProjectTask> get leaves => tasks.where((t) => !t.summary).toList();
  int get progress => isDemo
      ? 42
      : leaves.isEmpty
      ? 0
      : (leaves.fold<int>(0, (n, t) => n + t.progress) / leaves.length).round();

  factory Project.fromMppJson(String source, String fileName) {
    final data = jsonDecode(source);
    if (data is! Map<String, dynamic> ||
        data['schemaVersion'] != 1 ||
        data['tasks'] is! List) {
      throw const FormatException('本地 MPP 解析结果格式不正确。');
    }
    final resources = <ProjectResource>[];
    final resourceUids = <int>{};
    for (final raw in data['resources'] as List? ?? const []) {
      if (raw is! Map ||
          raw['uid'] is! int ||
          raw['uid'] <= 0 ||
          raw['id'] is! int ||
          raw['name'] is! String ||
          !resourceUids.add(raw['uid'] as int)) {
        throw const FormatException('MPP 资源内部 ID 或字段无效。');
      }
      resources.add(
        ProjectResource(uid: raw['uid'], id: raw['id'], name: raw['name']),
      );
    }
    final references = <ProjectTaskReference>[];
    final referenceUids = <int>{};
    for (final raw in data['taskReferences'] as List? ?? const []) {
      if (raw is! Map ||
          raw['uid'] is! int ||
          raw['uid'] <= 0 ||
          raw['id'] is! int ||
          raw['name'] is! String ||
          raw['summary'] is! bool ||
          raw['parentUid'] is! int ||
          raw['parentUid'] < 0 ||
          !referenceUids.add(raw['uid'] as int)) {
        throw const FormatException('MPP 任务引用字段无效。');
      }
      references.add(
        ProjectTaskReference(
          uid: raw['uid'],
          id: raw['id'],
          name: raw['name'],
          parentUid: raw['parentUid'],
          summary: raw['summary'],
        ),
      );
    }
    final tasks = <ProjectTask>[];
    final ids = <int>{}, uids = <int>{};
    DateTime date(Object? value) {
      final parsed = value is String ? DateTime.tryParse(value) : null;
      if (parsed == null) throw const FormatException('MPP 任务日期无效。');
      return DateTime(parsed.year, parsed.month, parsed.day);
    }

    for (final raw in data['tasks'] as List) {
      if (raw is! Map<String, dynamic> ||
          raw['id'] is! int ||
          raw['name'] is! String) {
        throw const FormatException('MPP 任务字段无效。');
      }
      final id = raw['id'] as int;
      if (!ids.add(id)) throw const FormatException('MPP 任务 ID 重复。');
      final uid = raw['uid'];
      if (uid != null && (uid is! int || uid < 1 || !uids.add(uid))) {
        throw const FormatException('MPP 任务内部 ID 无效或重复。');
      }
      final start = date(raw['start']), finish = date(raw['finish']);
      if (finish.isBefore(start)) {
        throw const FormatException('MPP 任务完成日期早于开始日期。');
      }
      final links = <TaskDependency>[];
      for (final link in (raw['dependencies'] as List? ?? [])) {
        if (link is! Map || link['id'] is! int) {
          throw const FormatException('MPP 任务依赖无效。');
        }
        links.add(
          TaskDependency(
            id: link['id'] as int,
            uid: link['uid'] as int?,
            type: link['type'] as String? ?? 'FINISH_START',
            lagDays: (link['lagDays'] as num?)?.toDouble() ?? 0,
            lagValue: (link['lagValue'] as num?)?.toDouble(),
            lagUnit: link['lagUnit'] as String?,
          ),
        );
      }
      DateTime? baselineStart, baselineFinish;
      if (raw['baselineStart'] != null && raw['baselineFinish'] != null) {
        baselineStart = date(raw['baselineStart']);
        baselineFinish = date(raw['baselineFinish']);
        if (baselineFinish.isBefore(baselineStart)) {
          baselineStart = null;
          baselineFinish = null;
        }
      }
      tasks.add(
        ProjectTask(
          id: id,
          uid: uid as int?,
          parentUid: raw['parentUid'] as int?,
          resourceUids: List<int>.unmodifiable(
            (raw['resourceUids'] as List? ?? const []).cast<int>(),
          ),
          name: raw['name'] as String,
          start: start,
          finish: finish,
          progress: ((raw['progress'] as num?)?.round() ?? 0).clamp(0, 100),
          level: ((raw['level'] as num?)?.toInt() ?? 1).clamp(1, 128),
          summary: raw['summary'] == true,
          milestone: raw['milestone'] == true,
          critical: raw['critical'] == true,
          resource: raw['resource'] as String? ?? '',
          notes: raw['notes'] as String? ?? '',
          durationDays: (raw['durationDays'] as num?)?.toDouble(),
          baselineStart: baselineStart,
          baselineFinish: baselineFinish,
          predecessor: links
              .map(
                (link) => '${link.id}${link.label == 'FS' ? '' : link.label}',
              )
              .join(', '),
          dependencies: List.unmodifiable(links),
        ),
      );
    }
    if ((tasks.isEmpty && data['noDisplayableTasks'] != true) ||
        tasks.length > 100000) {
      throw const FormatException('MPP 中没有可显示的任务，或任务数量过多。');
    }
    return Project(
      name: fileName,
      tasks: List.unmodifiable(tasks),
      sourceFormat: 'MPP',
      resources: List.unmodifiable(resources),
      taskReferences: List.unmodifiable(references),
      hasTaskOptions:
          data['resources'] is List && data['taskReferences'] is List,
      skippedTasks: (data['skippedTasks'] as num?)?.toInt() ?? 0,
      mppFileType: data['mppFileType'] as int?,
    );
  }

  factory Project.fromXml(String source, String fileName) {
    final doc = XmlDocument.parse(source);
    final root = doc.rootElement;
    if (root.name.local != 'Project') {
      throw const FormatException('请选择 Microsoft Project 导出的 XML（MSPDI）文件。');
    }
    String value(XmlElement e, String key, [String fallback = '']) =>
        e.childElements
            .where((c) => c.name.local == key)
            .firstOrNull
            ?.innerText ??
        fallback;
    final resources = <String, String>{};
    for (final e in root.descendants.whereType<XmlElement>().where(
      (e) => e.name.local == 'Resource',
    )) {
      resources[value(e, 'UID')] = value(e, 'Name');
    }
    final assigned = <String, List<String>>{};
    for (final e in root.descendants.whereType<XmlElement>().where(
      (e) => e.name.local == 'Assignment',
    )) {
      final name = resources[value(e, 'ResourceUID')];
      if (name != null && name.isNotEmpty) {
        assigned.putIfAbsent(value(e, 'TaskUID'), () => []).add(name);
      }
    }
    final tasks = <ProjectTask>[];
    final taskElements = root.childElements
        .where((e) => e.name.local == 'Tasks')
        .firstOrNull;
    final uidToId = {
      for (final e in taskElements?.childElements ?? <XmlElement>[])
        value(e, 'UID'): value(e, 'ID', value(e, 'UID')),
    };
    for (final e in taskElements?.childElements ?? <XmlElement>[]) {
      if (e.name.local != 'Task' ||
          value(e, 'UID') == '0' ||
          value(e, 'Name').isEmpty) {
        continue;
      }
      final start = DateTime.tryParse(value(e, 'Start'));
      final finish = DateTime.tryParse(value(e, 'Finish'));
      if (start == null || finish == null || finish.isBefore(start)) continue;
      tasks.add(
        ProjectTask(
          id: int.tryParse(value(e, 'ID', value(e, 'UID'))) ?? tasks.length + 1,
          name: value(e, 'Name'),
          start: DateTime(start.year, start.month, start.day),
          finish: DateTime(finish.year, finish.month, finish.day),
          progress: (int.tryParse(value(e, 'PercentComplete')) ?? 0).clamp(
            0,
            100,
          ),
          level: int.tryParse(value(e, 'OutlineLevel')) ?? 1,
          summary: value(e, 'Summary') == '1',
          milestone: value(e, 'Milestone') == '1',
          critical: value(e, 'Critical') == '1',
          resource: (assigned[value(e, 'UID')] ?? []).join('、'),
          predecessor: e.childElements
              .where((c) => c.name.local == 'PredecessorLink')
              .map(
                (c) =>
                    uidToId[value(c, 'PredecessorUID')] ??
                    value(c, 'PredecessorUID'),
              )
              .join(', '),
          notes: value(e, 'Notes'),
        ),
      );
    }
    if (tasks.isEmpty) throw const FormatException('文件中没有包含有效开始和完成日期的任务。');
    return Project(name: fileName, tasks: List.unmodifiable(tasks));
  }

  static Project demo() {
    final origin = DateTime(2026, 3, 2);
    ProjectTask task(
      int id,
      String name,
      int week,
      int weeks,
      int progress, {
      bool summary = false,
      bool milestone = false,
      bool critical = false,
      String resource = '',
      String predecessor = '',
      String notes = '',
    }) => ProjectTask(
      id: id,
      name: name,
      start: origin.add(Duration(days: week * 7 - (milestone ? 3 : 0))),
      finish: origin.add(
        Duration(days: week * 7 + (milestone ? -3 : weeks * 7 - 3)),
      ),
      progress: progress,
      summary: summary,
      level: summary ? 1 : 2,
      milestone: milestone,
      critical: critical,
      resource: resource,
      predecessor: predecessor,
      notes: notes,
    );
    return Project(
      name: '智能制造 MES 上线项目.mpp',
      isDemo: true,
      tasks: [
        task(1, '项目启动与规划', 0, 3, 100, summary: true),
        task(2, '项目章程与干系人识别', 0, 1, 100, resource: '张涛', notes: '明确项目目标与交付范围'),
        task(
          3,
          '需求调研与现状分析',
          1,
          2,
          100,
          resource: '李娜、王磊',
          predecessor: '2',
          notes: '完成生产现场调研',
        ),
        task(4, '项目启动会', 2, 1, 100, resource: '全部干系人', predecessor: '3'),
        task(5, '需求分析与方案设计', 3, 3, 92, summary: true),
        task(
          6,
          '业务流程梳理',
          3,
          2,
          100,
          resource: '李娜',
          predecessor: '4',
          notes: '覆盖生产、质量及仓储流程',
        ),
        task(
          7,
          '系统架构与接口设计',
          4,
          2,
          85,
          resource: '王磊',
          predecessor: '6',
          notes: 'ERP / WMS 接口规范',
        ),
        task(
          8,
          '详细设计评审',
          5,
          1,
          60,
          critical: true,
          resource: '张涛',
          predecessor: '7',
          notes: '需业务负责人确认',
        ),
        task(9, '开发与集成', 6, 3, 48, summary: true),
        task(
          10,
          '核心功能模块开发',
          6,
          2,
          60,
          resource: '陈晨、赵敏',
          predecessor: '8',
          notes: '工单、报工与追溯模块',
        ),
        task(
          11,
          '接口联调与数据迁移',
          7,
          2,
          35,
          critical: true,
          resource: '王磊',
          predecessor: '10',
          notes: '关键路径 · 关注接口依赖',
        ),
        task(
          12,
          '开发完成里程碑',
          9,
          0,
          0,
          milestone: true,
          resource: '项目组',
          predecessor: '11',
        ),
        task(13, '测试与验证', 9, 8, 15, summary: true),
        task(
          14,
          '系统集成测试',
          9,
          3,
          30,
          resource: '赵敏',
          predecessor: '11',
          notes: '覆盖主业务场景',
        ),
        task(
          15,
          '用户验收测试 UAT',
          10,
          4,
          10,
          resource: '李娜',
          predecessor: '14',
          notes: '关键用户参与验收',
        ),
        task(16, '性能与安全测试', 12, 3, 0, resource: '陈晨', predecessor: '14'),
        task(
          17,
          '缺陷修复与回归',
          13,
          3,
          0,
          critical: true,
          resource: '开发团队',
          predecessor: '15, 16',
        ),
        task(18, '培训与上线', 17, 3, 0, summary: true),
        task(19, '用户培训与操作手册', 17, 2, 0, resource: '李娜', predecessor: '17'),
        task(20, '生产环境部署', 18, 2, 0, resource: '王磊', predecessor: '19'),
        task(
          21,
          '上线切换预案评审',
          19,
          1,
          0,
          resource: '张涛',
          predecessor: '20',
          notes: '含回滚方案',
        ),
        task(
          22,
          '正式上线',
          20,
          0,
          0,
          milestone: true,
          resource: '全部干系人',
          predecessor: '21',
          notes: '正式切换生产环境',
        ),
      ],
    );
  }
}

String dateLabel(DateTime date) =>
    '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';

String projectCsv(Iterable<ProjectTask> tasks) {
  String escape(String value) => '"${value.replaceAll('"', '""')}"';
  return '\uFEFF${[
    ['ID', '任务名称', '工期', '开始日期', '完成日期', '前置任务', '资源名称', '完成百分比', '备注'],
    ...tasks.map((t) => ['${t.id}', t.name, t.duration, dateLabel(t.start), dateLabel(t.finish), t.predecessor, t.resource, '${t.progress}%', t.notes]),
  ].map((row) => row.map(escape).join(',')).join('\r\n')}';
}
