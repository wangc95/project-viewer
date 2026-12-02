import 'package:xml/xml.dart';

class ProjectTask {
  const ProjectTask({
    required this.id,
    required this.name,
    required this.start,
    required this.finish,
    this.progress = 0,
    this.level = 1,
    this.summary = false,
    this.milestone = false,
    this.critical = false,
    this.resource = '',
    this.predecessor = '',
    this.notes = '',
  });
  final int id;
  final String name;
  final DateTime start, finish;
  final int progress, level;
  final bool summary, milestone, critical;
  final String resource, predecessor, notes;
  String get duration => milestone
      ? '0 天'
      : '${((finish.difference(start).inDays + 1) / 7).ceil()} 周';
}

class Project {
  const Project({required this.name, required this.tasks, this.isDemo = false});
  final String name;
  final List<ProjectTask> tasks;
  final bool isDemo;
  DateTime get start =>
      tasks.map((t) => t.start).reduce((a, b) => a.isBefore(b) ? a : b);
  DateTime get finish =>
      tasks.map((t) => t.finish).reduce((a, b) => a.isAfter(b) ? a : b);
  List<ProjectTask> get leaves => tasks.where((t) => !t.summary).toList();
  int get progress => isDemo
      ? 42
      : (leaves.fold<int>(0, (n, t) => n + t.progress) / leaves.length).round();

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
