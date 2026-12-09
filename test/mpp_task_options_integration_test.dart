import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:project_viewer/models/mpp_task_change.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/services/mpp_edit_session.dart';
import 'package:project_viewer/services/mpp_writer_settings.dart';
import 'package:project_viewer/services/project_importer.dart';

void main() {
  final java = Platform.isWindows ? 'java.exe' : 'java';
  final ready =
      [
        if (Platform.environment['PROJECTVIEWER_PARSER_DIR']
            case final String dir)
          dir,
        'build/mpp-parser',
      ].any(
        (dir) =>
            File(p.join(dir, 'projectviewer-mpp-parser.jar')).existsSync() &&
            File(p.join(dir, 'runtime', 'bin', java)).existsSync(),
      );
  final configuration = MppWriterConfiguration(
    jarPath: _configuredPath('PROJECTVIEWER_ASPOSE_JAR'),
    licensePath: _configuredPath('PROJECTVIEWER_ASPOSE_LICENSE'),
  );
  final skip = !ready
      ? '需要构建本地解析器'
      : configuration.jarPath.isEmpty || configuration.licensePath.isEmpty
      ? '需要配置 Aspose.Tasks JAR 和有效许可证'
      : false;
  Future<_Fixture> open(String name) => _Fixture.open(name, configuration);

  group('licensed MPP task options', () {
    test(
      'moves a baselined leaf into a nested summary and out to root',
      () async {
        final fixture = await open('baseline.mpp');
        final original = fixture.original;
        final leaf = _task(original, 2);
        expect((leaf.id, leaf.parentUid, leaf.level), (2, 1, 2));
        expect(leaf.hasBaseline, isTrue);
        expect(leaf.resourceUids, isNotEmpty);
        expect(
          (_task(original, 9).parentUid, _task(original, 9).summary),
          (8, true),
        );
        _expectOrder(original, [1, 2, 3, 4, 7, 6, 5, 8, 9, 10, 11, 12, 13, 14]);

        final nested = await fixture.save(
          const MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: 2,
            parentUid: 9,
          ),
        );
        _expectOrder(nested, [1, 3, 4, 7, 6, 5, 8, 9, 10, 11, 2, 12, 13, 14]);
        final moved = _task(nested, 2);
        expect((moved.id, moved.parentUid, moved.level), (11, 9, 3));
        _expectLeafPreserved(moved, leaf);
        expect(
          nested.tasks.map(_baseline).toSet(),
          original.tasks.map(_baseline).toSet(),
        );
        expect(_task(nested, 1).start, _task(original, 7).start);
        expect(_task(nested, 9).finish, leaf.finish);
        expect(_task(nested, 9).progress, 60);
        expect(_task(nested, 8).finish, leaf.finish);
        expect(_links(nested), unorderedEquals(_links(original)));

        final root = await fixture.save(
          const MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: 2,
            parentUid: 0,
          ),
        );
        _expectOrder(root, [1, 3, 4, 7, 6, 5, 8, 9, 10, 11, 12, 13, 14, 2]);
        final promoted = _task(root, 2);
        expect((promoted.id, promoted.parentUid, promoted.level), (14, 0, 1));
        _expectLeafPreserved(promoted, leaf);
        expect(
          root.tasks.map(_baseline).toSet(),
          original.tasks.map(_baseline).toSet(),
        );
        expect(_schedule(_task(root, 9)), _schedule(_task(original, 9)));
        expect(_links(root), unorderedEquals(_links(original)));
      },
    );

    test(
      'creates a top summary with a new leaf and appends an ordinary child',
      () async {
        final fixture = await open('resources.mpp');
        const summaryName = 'Integration summary';
        const firstName = 'First real child';
        final firstStart = DateTime(2006, 8, 28);
        final firstFinish = DateTime(2006, 8, 29);
        final created = await fixture.save(
          MppTaskChange(
            operation: MppTaskOperation.add,
            name: summaryName,
            kind: MppTaskKind.summary,
            parentUid: 0,
            child: MppTaskChange(
              operation: MppTaskOperation.add,
              name: firstName,
              kind: MppTaskKind.ordinary,
              start: firstStart,
              finish: firstFinish,
              progress: 30,
            ),
          ),
        );
        final summary = created.tasks.singleWhere(
          (task) => task.name == summaryName,
        );
        final first = created.tasks.singleWhere(
          (task) => task.name == firstName,
        );
        _expectOrder(created, [2, 3, 4, summary.uid!, first.uid!]);
        expect(
          (summary.parentUid, summary.level, summary.summary),
          (0, 1, true),
        );
        expect(
          (first.parentUid, first.level, first.summary),
          (summary.uid, 2, false),
        );
        expect(
          (first.start, first.finish, first.progress),
          (firstStart, firstFinish, 30),
        );
        expect(
          (summary.start, summary.finish, summary.progress),
          (firstStart, firstFinish, 30),
        );

        const secondName = 'Second real child';
        final secondDay = DateTime(2006, 8, 31);
        final expanded = await fixture.save(
          MppTaskChange(
            operation: MppTaskOperation.add,
            name: secondName,
            kind: MppTaskKind.ordinary,
            parentUid: summary.uid,
            start: secondDay,
            finish: secondDay,
            progress: 90,
          ),
        );
        final second = expanded.tasks.singleWhere(
          (task) => task.name == secondName,
        );
        _expectOrder(expanded, [
          2,
          3,
          4,
          summary.uid!,
          first.uid!,
          second.uid!,
        ]);
        expect(
          (second.parentUid, second.level, second.summary),
          (summary.uid, 2, false),
        );
        expect(
          (second.start, second.finish, second.progress),
          (secondDay, secondDay, 90),
        );
        _expectLeafPreserved(_task(expanded, first.uid!), first);
        final updated = _task(expanded, summary.uid!);
        expect(
          (updated.start, updated.finish, updated.progress),
          (firstStart, secondDay, 50),
        );
      },
    );

    test(
      'creates a top summary from an existing assigned leaf by UID',
      () async {
        final fixture = await open('resources.mpp');
        final original = fixture.original;
        final leaf = _task(original, 2);
        expect((leaf.id, leaf.parentUid), (1, 0));
        expect(leaf.resourceUids, hasLength(3));
        const name = 'Summary for assigned task';
        final saved = await fixture.save(
          const MppTaskChange(
            operation: MppTaskOperation.add,
            name: name,
            kind: MppTaskKind.summary,
            childUid: 2,
          ),
        );
        final summary = saved.tasks.singleWhere((task) => task.name == name);
        final child = _task(saved, 2);
        _expectOrder(saved, [3, 4, summary.uid!, 2]);
        expect(
          (summary.parentUid, summary.level, summary.summary),
          (0, 1, true),
        );
        expect((child.id, child.parentUid, child.level), (4, summary.uid, 2));
        _expectLeafPreserved(child, leaf);
        expect(
          (summary.start, summary.finish, summary.progress),
          (leaf.start, leaf.finish, leaf.progress),
        );
        expect(_links(saved), unorderedEquals(_links(original)));
      },
    );

    test('creates, reuses, and detaches a work resource by UID', () async {
      final fixture = await open('project2019.mpp');
      final original = fixture.original;
      expect(original.resources, isEmpty);
      const resourceName = 'Integration test resource';
      final created = await fixture.save(
        const MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: 1,
          resources: [MppResourceChoice.newResource(resourceName)],
        ),
      );
      final resource = created.resources.single;
      expect(resource.uid, greaterThan(0));
      expect(resource.name, resourceName);
      expect(_task(created, 1).resourceUids, [resource.uid]);
      expect(_task(created, 1).resourceNames, [resourceName]);
      expect(_schedule(_task(created, 1)), _schedule(_task(original, 1)));

      final reused = await fixture.save(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: 2,
          resources: [MppResourceChoice.existing(resource.uid)],
        ),
      );
      expect(reused.resources.single.uid, resource.uid);
      expect(_task(reused, 1).resourceUids, [resource.uid]);
      expect(_task(reused, 2).resourceUids, [resource.uid]);
      expect(_schedule(_task(reused, 2)), _schedule(_task(original, 2)));

      final detached = await fixture.save(
        const MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: 2,
          resources: [],
        ),
      );
      expect(detached.resources.single.uid, resource.uid);
      expect(_task(detached, 1).resourceUids, [resource.uid]);
      expect(_task(detached, 2).resourceUids, isEmpty);
      expect(_task(detached, 2).resourceNames, isEmpty);
      expect(_schedule(_task(detached, 2)), _schedule(_task(original, 2)));
    });

    for (final (name, history, progress, hasBaseline) in [
      ('baseline.mpp', 'baseline', 0, true),
      ('resources.mpp', 'actual work', 100, false),
    ]) {
      test(
        'rejects detaching an assignment with $history without a backup',
        () async {
          final fixture = await open(name);
          final leaf = _task(fixture.original, 4);
          expect(leaf.resourceUids, isNotEmpty);
          expect((leaf.progress, leaf.hasBaseline), (progress, hasBaseline));
          await fixture.reject(
            const MppTaskChange(
              operation: MppTaskOperation.edit,
              uid: 4,
              resources: [],
            ),
            '已有实际工时、成本或基线记录',
          );
        },
      );
    }

    test(
      'adds, changes and removes typed links with signed native lag',
      () async {
        final fixture = await open('baseline.mpp');
        final original = fixture.original;
        const target = 11;
        const summary =
            12; // A different nested branch, not an ancestor of UID 11.
        expect(_task(original, target).dependencies, isEmpty);
        expect(_task(original, summary).summary, isTrue);
        final unrelated = _links(original, excluding: target);
        Future<void> edit(List<MppPredecessorChoice> choices) async {
          final saved = await fixture.save(
            MppTaskChange(
              operation: MppTaskOperation.edit,
              uid: target,
              predecessors: choices,
            ),
          );
          final task = _task(saved, target);
          expect(
            task.dependencies.map(
              (link) =>
                  (link.uid, link.id, link.type, link.lagValue, link.lagUnit),
            ),
            unorderedEquals(
              choices.map(
                (choice) => (
                  choice.uid,
                  _task(saved, choice.uid).id,
                  choice.type,
                  choice.lag,
                  choice.lagUnit,
                ),
              ),
            ),
          );
          expect(_links(saved, excluding: target), unorderedEquals(unrelated));
          expect(_schedule(task), _schedule(_task(original, target)));
        }

        await edit(const [
          MppPredecessorChoice(
            uid: 10,
            type: 'FINISH_START',
            lag: 1.5,
            lagUnit: 'DAYS',
          ),
          MppPredecessorChoice(
            uid: summary,
            type: 'START_START',
            lag: -2,
            lagUnit: 'HOURS',
          ),
        ]);
        await edit(const [
          MppPredecessorChoice(
            uid: 10,
            type: 'FINISH_FINISH',
            lag: -30,
            lagUnit: 'MINUTES',
          ),
          MppPredecessorChoice(
            uid: summary,
            type: 'START_FINISH',
            lag: 1.25,
            lagUnit: 'ELAPSED_DAYS',
          ),
        ]);
        await edit(const []);
      },
    );

    test(
      'rejects self-links and outline cycles without creating a backup',
      () async {
        final fixture = await open('baseline.mpp');
        expect(_task(fixture.original, 10).parentUid, 9);
        for (final predecessor in [10, 9]) {
          await fixture.reject(
            MppTaskChange(
              operation: MppTaskOperation.edit,
              uid: 10,
              predecessors: [MppPredecessorChoice(uid: predecessor)],
            ),
            '形成循环',
          );
        }
      },
    );
  }, skip: skip);
}

String _configuredPath(String variable) {
  final value = Platform.environment[variable]?.trim();
  return value == null || value.isEmpty ? '' : File(value).absolute.path;
}

ProjectTask _task(Project project, int uid) =>
    project.tasks.singleWhere((task) => task.uid == uid);

(DateTime, DateTime, int, double?) _schedule(ProjectTask task) =>
    (task.start, task.finish, task.progress, task.durationDays);

(int?, DateTime?, DateTime?) _baseline(ProjectTask task) =>
    (task.uid, task.baselineStart, task.baselineFinish);

Iterable<(int?, int?, String, double?, String?)> _links(
  Project project, {
  int? excluding,
}) sync* {
  for (final task in project.tasks) {
    if (task.uid == excluding) continue;
    for (final link in task.dependencies) {
      yield (task.uid, link.uid, link.type, link.lagValue, link.lagUnit);
    }
  }
}

void _expectLeafPreserved(ProjectTask after, ProjectTask before) {
  expect(after.uid, before.uid);
  expect(after.summary, isFalse);
  expect(after.name, before.name);
  expect(_schedule(after), _schedule(before));
  expect(_baseline(after), _baseline(before));
  expect(after.resourceUids, before.resourceUids);
  expect(after.resource, before.resource);
}

void _expectOrder(Project project, List<int> uids) {
  expect(project.tasks.map((task) => task.uid), uids);
  expect(project.tasks.map((task) => task.id), [
    for (var i = 1; i <= uids.length; i++) i,
  ]);
  expect(
    project.taskReferences.map(
      (ref) => (ref.uid, ref.id, ref.parentUid, ref.summary),
    ),
    unorderedEquals(
      project.tasks.map(
        (task) => (task.uid, task.id, task.parentUid, task.summary),
      ),
    ),
  );
  for (final task in project.tasks) {
    for (final link in task.dependencies) {
      expect(
        link.id,
        _task(project, link.uid!).id,
        reason: 'predecessor row ID for task UID ${task.uid}',
      );
    }
  }
}

class _Fixture {
  _Fixture(this._file, this.original, this._session, this._bytes);

  final File _file;
  final Project original;
  final MppEditSession _session;
  Uint8List _bytes;

  static Future<_Fixture> open(
    String name,
    MppWriterConfiguration configuration,
  ) async {
    final temp = await Directory.systemTemp.createTemp(
      'projectviewer-mpp-options-',
    );
    addTearDown(() => temp.delete(recursive: true));
    final file = await File(p.join('test', 'fixtures', 'mpp', name))
        .copy(p.join(temp.path, name));
    final bytes = await file.readAsBytes();
    final project = await ProjectImporter.read(bytes, name);
    expect(
      project.hasTaskOptions,
      isTrue,
      reason: 'Rebuild the bundled MPP parser to run the task option tests.',
    );
    final session = await MppEditSession.open(
      file.path,
      project,
      sha256.convert(bytes).toString(),
      configuration: configuration,
    );
    return _Fixture(file, project, session, bytes);
  }

  Future<Project> save(MppTaskChange change) async {
    final result = await _session.save(change);
    final bytes = await _file.readAsBytes();
    expect(result.sizeBytes, bytes.length);
    expect(bytes, isNot(equals(_bytes)));
    await _expectOnlyOriginal();
    _bytes = bytes;
    return ProjectImporter.read(bytes, original.name);
  }

  Future<void> reject(MppTaskChange change, String message) async {
    await expectLater(
      _session.save(change),
      throwsA(
        isA<MppWriteException>().having(
          (error) => error.message,
          'message',
          allOf(contains(message), contains('未覆盖')),
        ),
      ),
    );
    expect(await _file.readAsBytes(), _bytes);
    await _expectOnlyOriginal();
  }

  Future<void> _expectOnlyOriginal() async {
    expect(
      await _file.parent
          .list(followLinks: false)
          .map((entry) => p.basename(entry.path))
          .toList(),
      [p.basename(_file.path)],
      reason: 'no backup or staging directory should remain next to the MPP',
    );
  }
}
