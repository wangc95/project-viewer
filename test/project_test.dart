import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/project.dart';

void main() {
  test('MSPDI imports namespaces, hierarchy, resources, dependencies and milestones', () {
    final project = Project.fromXml(
      File('assets/examples/sample-project.xml').readAsStringSync(),
      'sample.xml',
    );
    expect(project.tasks.length, 4);
    expect(project.tasks.first.summary, isTrue);
    expect(project.tasks[1].resource, '张涛');
    expect(project.tasks[2].resource, '李娜');
    expect(project.tasks[2].predecessor, '2');
    expect(project.tasks[2].critical, isTrue);
    expect(project.tasks.last.milestone, isTrue);
    expect(project.tasks.last.duration, '0 天');
    expect(project.progress, 33);
  });
  test('resolves predecessor UIDs to displayed task IDs', () {
    final source = File('assets/examples/sample-project.xml')
        .readAsStringSync()
        .replaceAll('<UID>2</UID><ID>2</ID>', '<UID>102</UID><ID>2</ID>')
        .replaceAll(
          '<PredecessorUID>2</PredecessorUID>',
          '<PredecessorUID>102</PredecessorUID>',
        );
    final project = Project.fromXml(source, 'uids.xml');
    expect(project.tasks[2].predecessor, '2');
  });

  test('rejects documents without usable Project tasks', () {
    expect(() => Project.fromXml('<Other/>', 'bad.xml'), throwsFormatException);
    expect(
      () => Project.fromXml(
        '<Project><Tasks><Task><Name>No dates</Name></Task></Tasks></Project>',
        'empty.xml',
      ),
      throwsFormatException,
    );
    expect(
      () => Project.fromXml('<Project>', 'broken.xml'),
      throwsA(isA<Exception>()),
    );
  });
  test('CSV preserves commas, quotes and newlines for Excel', () {
    final task = ProjectTask(
      id: 1,
      name: '设计,"评审"',
      start: DateTime(2026, 12, 1),
      finish: DateTime(2026, 12, 2),
      notes: '第一行\n第二行',
    );
    final csv = projectCsv([task]);
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(csv, contains('"设计,""评审"""'));
    expect(csv, contains('"第一行\n第二行"'));
  });
}
