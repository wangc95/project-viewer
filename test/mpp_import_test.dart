import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/services/project_importer.dart';

void main() {
  final ready = File('build/mpp-parser/runtime/bin/java').existsSync();
  test('MPP JSON retains actual duration, dependency type and baseline', () {
    final project = Project.fromMppJson(
      jsonEncode({
        'schemaVersion': 1,
        'tasks': [
          {
            'id': 3,
            'uid': 27,
            'name': '实际任务',
            'start': '2026-12-02T08:00',
            'finish': '2026-12-09T17:00',
            'progress': 65,
            'durationDays': 5,
            'critical': true,
            'dependencies': [
              {'id': 1, 'type': 'START_START', 'lagDays': 2},
            ],
            'baselineStart': '2026-12-01T08:00',
            'baselineFinish': '2026-12-08T17:00',
          },
        ],
      }),
      '实际.mpp',
    );
    expect(project.sourceFormat, 'MPP');
    expect(project.tasks.single.uid, 27);
    expect(project.tasks.single.duration, '5 天');
    expect(project.tasks.single.predecessor, '1SS');
    expect(project.tasks.single.links.single.lagDays, 2);
    expect(project.hasBaseline, isTrue);
    expect(project.progress, 65);
  });
  test('rejects invalid schema or an unexplained empty task list', () {
    expect(() => Project.fromMppJson('{}', 'bad.mpp'), throwsFormatException);
    expect(
      () => Project.fromMppJson('{"schemaVersion":1,"tasks":[]}', 'empty.mpp'),
      throwsFormatException,
    );
  });
  test('accepts a valid MPP with no displayable tasks', () {
    final project = Project.fromMppJson(
      '{"schemaVersion":1,"mppFileType":14,"tasks":[],"noDisplayableTasks":true}',
      'empty.mpp',
    );
    expect(project.tasks, isEmpty);
    expect(project.mppFileType, 14);
    expect(project.progress, 0);
  });
  test('rejects empty, unsupported and fake MPP input', () async {
    await expectLater(
      ProjectImporter.read(Uint8List(0), 'empty.mpp'),
      throwsA(isA<ProjectImportException>()),
    );
    await expectLater(
      ProjectImporter.read(Uint8List.fromList([1, 2, 3]), 'fake.mpp'),
      throwsA(isA<ProjectImportException>()),
    );
    await expectLater(
      ProjectImporter.read(Uint8List.fromList([1]), 'file.mpx'),
      throwsA(isA<ProjectImportException>()),
    );
  });
  test('truncated OLE binary fails instead of returning sample data', () async {
    final header = Uint8List.fromList([
      0xd0,
      0xcf,
      0x11,
      0xe0,
      0xa1,
      0xb1,
      0x1a,
      0xe1,
    ]);
    await expectLater(
      ProjectImporter.read(header, 'truncated.mpp'),
      throwsA(isA<ProjectImportException>()),
    );
  }, skip: ready ? false : '需要构建本地解析器');
  test('real MPP is parsed offline using the bundled Java runtime', () async {
    final file = File('test/fixtures/mpp/baseline.mpp');
    final before = await file.readAsBytes();
    final project = await ProjectImporter.read(before, '真实基线.mpp');
    expect(project.name, '真实基线.mpp');
    expect(project.tasks.length, 14);
    expect(project.tasks.first.summary, isTrue);
    expect(project.tasks[1].resource, 'Wade Golden');
    expect(project.tasks[1].duration, '3 天');
    expect(project.hasBaseline, isTrue);
    expect(await file.readAsBytes(), before);
  }, skip: ready ? false : '运行 scripts/build-mpp-parser.sh 后启用真实 MPP 集成测试');
  test('legacy MPP and password protection are handled', () async {
    final old = await ProjectImporter.read(
      await File('test/fixtures/mpp/project2000.mpp').readAsBytes(),
      'old.mpp',
    );
    expect(old.tasks.length, 30);
    await expectLater(
      ProjectImporter.read(
        await File('test/fixtures/mpp/password.mpp').readAsBytes(),
        'locked.mpp',
      ),
      throwsA(isA<ProjectImportException>()),
    );
  }, skip: ready ? false : '需要构建本地解析器');
  test(
    'direct-path readFile parses real MPP and recovers after errors',
    () async {
      final baseline = await ProjectImporter.readFile(
        'test/fixtures/mpp/baseline.mpp',
      );
      expect(baseline.name, 'baseline.mpp');
      expect(baseline.tasks.length, 14);
      await expectLater(
        ProjectImporter.readFile('test/fixtures/mpp/password.mpp'),
        throwsA(isA<ProjectImportException>()),
      );
      await expectLater(
        ProjectImporter.readFile('test/fixtures/mpp/does-not-exist.mpp'),
        throwsA(isA<ProjectImportException>()),
      );
      // Worker remains healthy and reusable after failed parses.
      final modern = await ProjectImporter.readFile(
        'test/fixtures/mpp/project2019.mpp',
        name: '自定义名称.mpp',
      );
      expect(modern.name, '自定义名称.mpp');
      expect(modern.tasks.length, 30);
    },
    skip: ready ? false : '需要构建本地解析器',
  );
}
