import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/project.dart';

void main() {
  test(
    'XML preserves resource metadata and only actual planned timephased work',
    () {
      final project = Project.fromXml(
        '''<Project xmlns="http://schemas.microsoft.com/project">
      <MinutesPerWeek>1800</MinutesPerWeek><CurrencySymbol>€</CurrencySymbol>
      <Resources><Resource><UID>12</UID><ID>2</ID><Name>Ada</Name><Type>1</Type>
      <MaxUnits>0.5</MaxUnits><StandardRate>120</StandardRate><StandardRateFormat>2</StandardRateFormat>
      <Group>Engineering</Group><Work>PT12H</Work><Cost>1440</Cost></Resource>
      <Resource><UID>13</UID><ID>3</ID><Name>Unknown</Name></Resource></Resources>
      <Tasks><Task><UID>101</UID><ID>1</ID><Name>Design</Name>
      <Start>2026-12-01T08:00:00</Start><Finish>2026-12-04T17:00:00</Finish></Task></Tasks>
      <Assignments><Assignment><TaskUID>101</TaskUID><ResourceUID>12</ResourceUID><Units>0.5</Units>
      <Start>2026-12-01T08:00:00</Start><Finish>2026-12-04T17:00:00</Finish><Work>PT12H</Work><Cost>1440</Cost>
      <TimephasedData><Type>1</Type><Start>2026-12-01T08:00:00</Start><Finish>2026-12-01T12:00:00</Finish><Value>PT4H</Value></TimephasedData>
      <TimephasedData><Type>2</Type><Start>2026-12-01T08:00:00</Start><Finish>2026-12-01T12:00:00</Finish><Value>PT3H</Value></TimephasedData>
      </Assignment></Assignments></Project>''',
        'resource.xml',
      );
      expect(project.resources.first.maxUnits, 50);
      expect(project.resources.first.standardRate, 120);
      expect(project.resources.first.rateUnit, 'h');
      expect(project.resources.last.workHours, isNull);
      expect(project.tasks.single.uid, 101);
      expect(project.tasks.single.resourceUids, [12]);
      expect(project.assignments.single.periods.single.workHours, 4);
      expect(project.assignments.single.workHours, 12);
      expect(project.assignments.single.cost, 1440);
      expect(project.minutesPerWeek, 1800);
      expect(project.currencySymbol, '€');
    },
  );

  Map<String, Object?> source() => {
    'schemaVersion': 1,
    'tasks': [
      {
        'id': 1,
        'uid': 101,
        'name': 'Task',
        'start': '2026-12-01',
        'finish': '2026-12-03',
      },
    ],
    'resources': [
      {
        'uid': 12,
        'id': 2,
        'name': 'Ada',
        'type': 'work',
        'maxUnits': 100,
        'standardRate': 120,
        'rateUnit': 'h',
      },
    ],
    'assignments': [
      {
        'resourceUid': 12,
        'taskUid': 101,
        'workHours': 8,
        'cost': 960,
        'periods': [
          {
            'start': '2026-12-01T08:00:00',
            'finish': '2026-12-01T16:00:00',
            'workHours': 8,
          },
        ],
      },
    ],
    'minutesPerWeek': 1800,
    'currencySymbol': '€',
  };

  test('MPP JSON retains resource and assignment metrics', () {
    final project = Project.fromMppJson(jsonEncode(source()), 'a.mpp');
    expect(project.resources.single.maxUnits, 100);
    expect(project.assignments.single.periods.single.workHours, 8);
    expect(project.assignments.single.cost, 960);
    expect(project.minutesPerWeek, 1800);
    expect(project.currencySymbol, '€');
  });

  test('MPP JSON rejects invalid period values and unknown resources', () {
    final data = source();
    final assignment = (data['assignments'] as List).single as Map;
    assignment['resourceUid'] = 999;
    expect(
      () => Project.fromMppJson(jsonEncode(data), 'bad.mpp'),
      throwsFormatException,
    );
    assignment['resourceUid'] = 12;
    ((assignment['periods'] as List).single as Map)['workHours'] = -1;
    expect(
      () => Project.fromMppJson(jsonEncode(data), 'bad.mpp'),
      throwsFormatException,
    );
  });

  test('demo has explicit sample assignments linked to actual demo tasks', () {
    final project = Project.demo();
    expect(project.resources, isNotEmpty);
    expect(project.assignments, isNotEmpty);
    for (final assignment in project.assignments) {
      expect(project.tasks.any((t) => t.uid == assignment.taskUid), isTrue);
      expect(
        project.resources.any((r) => r.uid == assignment.resourceUid),
        isTrue,
      );
    }
  });
}
