import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:project_viewer/models/mpp_task_change.dart';
import 'package:project_viewer/services/mpp_edit_session.dart';
import 'package:project_viewer/services/mpp_writer_settings.dart';
import 'package:project_viewer/services/project_importer.dart';

void main() {
  final java = Platform.isWindows ? 'java.exe' : 'java';
  final ready = File('build/mpp-parser/runtime/bin/$java').existsSync();
  final licensedConfiguration = MppWriterConfiguration(
    jarPath: _fixturePath('PROJECTVIEWER_ASPOSE_JAR'),
    licensePath: _fixturePath('PROJECTVIEWER_ASPOSE_LICENSE'),
  );
  final licensed =
      licensedConfiguration.jarPath.isNotEmpty &&
      licensedConfiguration.licensePath.isNotEmpty;
  final licensedSkip = !ready
      ? '需要构建本地解析器'
      : !licensed
      ? '需要配置 Aspose.Tasks JAR 和有效许可证'
      : false;

  test('keeps old formats read-only even with a writer configured', () async {
    final file = File('test/fixtures/mpp/project2000.mpp');
    final bytes = await file.readAsBytes();
    final project = await ProjectImporter.read(bytes, 'project2000.mpp');
    final configuration = await _nonAsposeFiles(await _tempDirectory());
    await expectLater(
      MppEditSession.open(
        file.path,
        project,
        sha256.convert(bytes).toString(),
        configuration: configuration,
      ),
      _writeFailure(contains('Project 2010')),
    );
    expect(await file.readAsBytes(), bytes);
  }, skip: ready ? false : '需要构建本地解析器');

  test('modern MPP remains readable without configured writer paths', () async {
    final file = File('test/fixtures/mpp/baseline.mpp');
    final bytes = await file.readAsBytes();
    final project = await ProjectImporter.read(bytes, 'baseline.mpp');
    expect(project.mppFileType, 14);
    expect(project.tasks, isNotEmpty);
    await expectLater(
      MppEditSession.open(file.path, project, sha256.convert(bytes).toString()),
      _writeFailure(
        allOf(contains('欢迎页设置'), contains('JAR'), contains('有效许可证')),
      ),
    );
    expect(await file.readAsBytes(), bytes);
  }, skip: ready ? false : '需要构建本地解析器');

  test('invalid or missing writer paths leave modern MPP read-only', () async {
    final temp = await _tempDirectory();
    final configuration = await _nonAsposeFiles(temp);
    final file = File('test/fixtures/mpp/baseline.mpp');
    final bytes = await file.readAsBytes();
    final project = await ProjectImporter.read(bytes, 'baseline.mpp');
    final digest = sha256.convert(bytes).toString();
    await expectLater(
      MppEditSession.open(
        file.path,
        project,
        digest,
        configuration: MppWriterConfiguration(
          jarPath: configuration.licensePath,
          licensePath: configuration.licensePath,
        ),
      ),
      _writeFailure(
        allOf(contains('欢迎页设置'), contains('JAR'), contains('.jar')),
      ),
    );
    await expectLater(
      MppEditSession.open(
        file.path,
        project,
        digest,
        configuration: MppWriterConfiguration(jarPath: configuration.jarPath),
      ),
      _writeFailure(
        allOf(contains('欢迎页设置'), contains('许可证'), contains('.lic')),
      ),
    );
    await expectLater(
      MppEditSession.open(
        file.path,
        project,
        digest,
        configuration: MppWriterConfiguration(
          jarPath: configuration.jarPath,
          licensePath: '${temp.path}/missing.lic',
        ),
      ),
      _writeFailure(allOf(contains('欢迎页设置'), contains('许可证'), contains('不存在'))),
    );
    expect(await file.readAsBytes(), bytes);
  }, skip: ready ? false : '需要构建本地解析器');

  test(
    'points to settings when the configured JAR cannot load the SDK',
    () async {
      final temp = await _tempDirectory();
      final configuration = await _nonAsposeFiles(temp);
      final file = await File('test/fixtures/mpp/baseline.mpp')
          .copy('${temp.path}/baseline.mpp');
      final bytes = await file.readAsBytes();
      final project = await ProjectImporter.read(bytes, 'baseline.mpp');
      await expectLater(
        MppEditSession.open(
          file.path,
          project,
          sha256.convert(bytes).toString(),
          configuration: configuration,
        ),
        _writeFailure(
          allOf(contains('欢迎页设置'), contains('无法加载'), contains('JAR')),
        ),
      );
      expect(await file.readAsBytes(), bytes);
    },
    skip: ready ? false : '需要构建本地解析器',
  );

  for (final name in ['baseline.mpp', 'resources.mpp', 'project2019.mpp']) {
    test(
      'renames an existing task in $name without losing schedule data',
      () async {
        final temp = await _tempDirectory();
        final file = await File('test/fixtures/mpp/$name')
            .copy('${temp.path}/$name');
        final original = await file.readAsBytes();
        final project = await ProjectImporter.read(original, name);
        final task = project.tasks.firstWhere(
          (item) => !item.summary && !item.milestone,
        );
        final session = await MppEditSession.open(
          file.path,
          project,
          sha256.convert(original).toString(),
          configuration: licensedConfiguration,
        );
        const newName = '改名后的任务';
        final staged = await session.save(
          MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: task.uid,
            name: newName,
          ),
        );
        await _expectStagedDraft(file, staged, original);
        expect(session.hasUnsavedChanges, isTrue);
        expect(await file.readAsBytes(), original);
        final result = (await session.commit())!;
        expect(session.hasUnsavedChanges, isFalse);
        final bytes = await _expectSavedBytes(file, result, original);
        await _expectFiles(file);
        final reopened = await ProjectImporter.read(bytes, name);
        final updated = reopened.tasks.singleWhere(
          (item) => item.uid == task.uid,
        );
        expect(updated.name, newName);
        expect(updated.start, task.start);
        expect(updated.finish, task.finish);
        expect(updated.duration, task.duration);
        expect(updated.resource, task.resource);
        expect(updated.baselineStart, task.baselineStart);
        expect(updated.baselineFinish, task.baselineFinish);
        expect(
          reopened.tasks.map((item) => item.uid),
          project.tasks.map((item) => item.uid),
        );
      },
      skip: licensedSkip,
    );
  }

  test(
    'a stale session does not overwrite a later save or add a backup',
    () async {
      const name = 'resources.mpp';
      final temp = await _tempDirectory();
      final file = await File('test/fixtures/mpp/$name')
          .copy('${temp.path}/$name');
      final original = await file.readAsBytes();
      final project = await ProjectImporter.read(original, name);
      final task = project.tasks.firstWhere((item) => !item.summary);
      Future<MppEditSession> open() => MppEditSession.open(
        file.path,
        project,
        sha256.convert(original).toString(),
        configuration: licensedConfiguration,
      );
      final first = await open();
      final stale = await open();
      final staged = await first.save(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: task.uid,
          name: 'First edit',
        ),
      );
      await _expectStagedDraft(file, staged, original);
      expect(await file.readAsBytes(), original);
      final saved = (await first.commit())!;
      final bytes = await _expectSavedBytes(file, saved, original);
      await _expectFiles(file);
      await expectLater(
        stale.save(
          MppTaskChange(
            operation: MppTaskOperation.edit,
            uid: task.uid,
            name: 'Stale edit',
          ),
        ),
        _writeFailure(allOf(contains('外部修改'), contains('未覆盖'))),
      );
      expect(await file.readAsBytes(), bytes);
      await _expectFiles(file);
    },
    skip: licensedSkip,
  );

  test('a manual finish-date edit can be followed by another save', () async {
    const name = 'project2019.mpp';
    final temp = await _tempDirectory();
    final file = await File('test/fixtures/mpp/$name')
        .copy('${temp.path}/$name');
    final original = await file.readAsBytes();
    final project = await ProjectImporter.read(original, name);
    final task = project.tasks.first;
    final session = await MppEditSession.open(
      file.path,
      project,
      sha256.convert(original).toString(),
      configuration: licensedConfiguration,
    );
    final finish = DateTime(2018, 10, 19);
    final staged = await session.save(
      MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: task.uid,
        finish: finish,
      ),
    );
    await _expectStagedDraft(file, staged, original);
    expect(await file.readAsBytes(), original);
    final saved = (await session.commit())!;
    final afterDateEdit = await _expectSavedBytes(file, saved, original);
    await _expectFiles(file);
    const notes = '修改日期后再次保存';
    final stagedAgain = await session.save(
      MppTaskChange(
        operation: MppTaskOperation.edit,
        uid: task.uid,
        notes: notes,
      ),
    );
    await _expectStagedDraft(file, stagedAgain, afterDateEdit);
    expect(await file.readAsBytes(), afterDateEdit);
    final savedAgain = (await session.commit())!;
    final bytes = await _expectSavedBytes(file, savedAgain, afterDateEdit);
    await _expectFiles(file);
    final reopened = await ProjectImporter.read(bytes, name);
    final updated = reopened.tasks.singleWhere((item) => item.uid == task.uid);
    expect(updated.start, task.start);
    expect(updated.finish, finish);
    expect(updated.notes, notes);
  }, skip: licensedSkip);

  test(
    'licensed MPP saves add, edit and delete in place without new backups',
    () async {
      final temp = await _tempDirectory();
      final file = await File('test/fixtures/mpp/baseline.mpp')
          .copy('${temp.path}/计划.mpp');
      final backup = await File('test/fixtures/mpp/resources.mpp').copy(
        p.join(
          temp.path,
          'ProjectViewer-backup-11111111-1111-4111-8111-111111111111.mpp',
        ),
      );
      final backupBytes = await backup.readAsBytes();
      Future<void> expectUnchangedBackup() async {
        await _expectFiles(file, existingBackup: backup);
        expect(await backup.readAsBytes(), backupBytes);
      }

      final original = await file.readAsBytes();
      final project = await ProjectImporter.read(original, '计划.mpp');
      final session = await MppEditSession.open(
        file.path,
        project,
        sha256.convert(original).toString(),
        configuration: licensedConfiguration,
      );
      final stagedAdd = await session.save(
        MppTaskChange(
          operation: MppTaskOperation.add,
          name: '新增任务',
          start: DateTime(2026, 12, 8),
          finish: DateTime(2026, 12, 9),
          progress: 0,
        ),
      );
      await _expectStagedDraft(file, stagedAdd, original);
      expect(await file.readAsBytes(), original);
      final saved = (await session.commit())!;
      final afterAdd = await _expectSavedBytes(file, saved, original);
      await expectUnchangedBackup();
      expect(saved.project.hasBaseline, isTrue);
      expect(saved.project.tasks.length, project.tasks.length + 1);
      final added = saved.project.tasks.singleWhere(
        (task) => task.name == '新增任务',
      );
      final reopenedAfterAdd = await ProjectImporter.read(afterAdd, '计划.mpp');
      expect(
        reopenedAfterAdd.tasks
            .singleWhere((task) => task.uid == added.uid)
            .name,
        added.name,
      );

      final stagedEdit = await session.save(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: added.uid,
          name: '已编辑',
          progress: 25,
          notes: '本地备注',
        ),
      );
      await _expectStagedDraft(file, stagedEdit, afterAdd);
      expect(await file.readAsBytes(), afterAdd);
      final edited = (await session.commit())!;
      final afterEdit = await _expectSavedBytes(file, edited, afterAdd);
      await expectUnchangedBackup();
      final reopened = await ProjectImporter.read(afterEdit, '计划.mpp');
      final updated = reopened.tasks.singleWhere(
        (task) => task.uid == added.uid,
      );
      expect(updated.name, '已编辑');
      expect(updated.notes, '本地备注');
      expect(updated.progress, 25);
      expect(
        reopened.tasks.firstWhere((task) => task.hasBaseline).baselineStart,
        project.tasks.firstWhere((task) => task.hasBaseline).baselineStart,
      );

      final summary = reopened.tasks.firstWhere((task) => task.summary);
      await expectLater(
        session.save(
          MppTaskChange(operation: MppTaskOperation.delete, uid: summary.uid),
        ),
        _writeFailure(contains('不能删除汇总任务')),
      );
      expect(await file.readAsBytes(), afterEdit);
      await expectUnchangedBackup();

      final stagedDelete = await session.save(
        MppTaskChange(operation: MppTaskOperation.delete, uid: added.uid),
      );
      await _expectStagedDraft(file, stagedDelete, afterEdit);
      expect(await file.readAsBytes(), afterEdit);
      final deleted = (await session.commit())!;
      final bytes = await _expectSavedBytes(file, deleted, afterEdit);
      await expectUnchangedBackup();
      final afterDelete = await ProjectImporter.read(bytes, '计划.mpp');
      expect(
        afterDelete.tasks.map((task) => task.uid),
        project.tasks.map((task) => task.uid),
      );
    },
    skip: licensedSkip,
    timeout: const Timeout(Duration(minutes: 15)),
  );

  test(
    'consecutive edits accumulate in the draft and discard leaves the original',
    () async {
      const name = 'baseline.mpp';
      final temp = await _tempDirectory();
      final file = await File('test/fixtures/mpp/$name')
          .copy('${temp.path}/$name');
      final original = await file.readAsBytes();
      final project = await ProjectImporter.read(original, name);
      final task = project.tasks.firstWhere(
        (item) => !item.summary && !item.milestone,
      );
      final session = await MppEditSession.open(
        file.path,
        project,
        sha256.convert(original).toString(),
        configuration: licensedConfiguration,
      );
      expect(await session.commit(), isNull);
      final first = await session.save(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: task.uid,
          name: '第一次修改',
        ),
      );
      await _expectStagedDraft(file, first, original);
      final second = await session.save(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: task.uid,
          notes: '第二次修改',
        ),
      );
      await _expectStagedDraft(file, second, original);
      expect(await file.readAsBytes(), original);
      final draft = await _draftFile(file).readAsBytes();
      final draftProject = await ProjectImporter.read(draft, name);
      final drafted = draftProject.tasks.singleWhere(
        (item) => item.uid == task.uid,
      );
      expect(drafted.name, '第一次修改');
      expect(drafted.notes, '第二次修改');

      await session.discard();
      expect(session.hasUnsavedChanges, isFalse);
      expect(await file.readAsBytes(), original);
      await _expectFiles(file);
    },
    skip: licensedSkip,
    timeout: const Timeout(Duration(minutes: 15)),
  );

  test(
    'quick metadata edits stay in the pending log until commit',
    () async {
      const name = 'baseline.mpp';
      final temp = await _tempDirectory();
      final file = await File('test/fixtures/mpp/$name')
          .copy('${temp.path}/$name');
      final original = await file.readAsBytes();
      final project = await ProjectImporter.read(original, name);
      final task = project.tasks.firstWhere(
        (item) => !item.summary && !item.milestone,
      );
      final session = await MppEditSession.open(
        file.path,
        project,
        sha256.convert(original).toString(),
        configuration: licensedConfiguration,
      );
      final preview = await session.applyTask(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: task.uid,
          backgroundColor: '#fef3c7',
        ),
      );
      expect(
        preview.project.tasks
            .singleWhere((t) => t.uid == task.uid)
            .backgroundColor,
        '#FEF3C7',
      );
      expect(session.hasUnsavedChanges, isTrue);
      expect(await file.readAsBytes(), original);
      final pending = File('${_draftFile(file).path}.json');
      expect(await pending.exists(), isTrue);
      expect(await _draftFile(file).exists(), isFalse);

      final committed = (await session.commit())!;
      final bytes = await _expectSavedBytes(file, committed, original);
      await _expectFiles(file);
      final reopened = await ProjectImporter.read(bytes, name);
      expect(
        reopened.tasks.singleWhere((t) => t.uid == task.uid).backgroundColor,
        '#FEF3C7',
      );
    },
    skip: licensedSkip,
    timeout: const Timeout(Duration(minutes: 15)),
  );

  test(
    'quick add and edit stay pending and map the temporary UID on commit',
    () async {
      const name = 'baseline.mpp';
      final temp = await _tempDirectory();
      final file = await File('test/fixtures/mpp/$name')
          .copy('${temp.path}/$name');
      final original = await file.readAsBytes();
      final project = await ProjectImporter.read(original, name);
      final session = await MppEditSession.open(
        file.path,
        project,
        sha256.convert(original).toString(),
        configuration: licensedConfiguration,
      );
      final addedResult = await session.applyTask(
        MppTaskChange(
          operation: MppTaskOperation.add,
          name: '新增任务',
          start: DateTime(2026, 12, 8),
          finish: DateTime(2026, 12, 9),
          progress: 0,
          notes: '待保存',
        ),
      );
      final added = addedResult.project.tasks.last;
      expect(added.name, '新增任务');
      expect(added.uid, isNotNull);
      expect(added.uid!, lessThan(0));
      final editedResult = await session.applyTask(
        MppTaskChange(
          operation: MppTaskOperation.edit,
          uid: added.uid,
          name: '新增后改名',
          notes: '已修改',
        ),
      );
      expect(editedResult.project.tasks.last.name, '新增后改名');
      expect(await file.readAsBytes(), original);
      final pending = File('${_draftFile(file).path}.json');
      expect(await pending.exists(), isTrue);

      final committed = (await session.commit())!;
      final bytes = await _expectSavedBytes(file, committed, original);
      await _expectFiles(file);
      final reopened = await ProjectImporter.read(bytes, name);
      final saved = reopened.tasks.singleWhere((task) => task.name == '新增后改名');
      expect(saved.uid, greaterThan(0));
      expect(saved.notes, '已修改');
      expect(
        committed.project.tasks.any((task) => task.name == '新增后改名'),
        isTrue,
      );
    },
    skip: licensedSkip,
    timeout: const Timeout(Duration(minutes: 15)),
  );

  test(
    'quick delete stays pending and adding then deleting cancels out',
    () async {
      const name = 'baseline.mpp';
      final temp = await _tempDirectory();
      final file = await File('test/fixtures/mpp/$name')
          .copy('${temp.path}/$name');
      final original = await file.readAsBytes();
      final project = await ProjectImporter.read(original, name);
      final session = await MppEditSession.open(
        file.path,
        project,
        sha256.convert(original).toString(),
        configuration: licensedConfiguration,
      );

      final added = await session.applyTask(
        MppTaskChange(
          operation: MppTaskOperation.add,
          name: '临时新增任务',
          start: DateTime(2026, 12, 8),
          finish: DateTime(2026, 12, 9),
          progress: 0,
        ),
      );
      final tempUid = added.project.tasks.last.uid!;
      final cancelled = await session.applyTask(
        MppTaskChange(operation: MppTaskOperation.delete, uid: tempUid),
      );
      expect(cancelled.project.tasks, hasLength(project.tasks.length));
      expect(session.hasUnsavedChanges, isFalse);
      expect(await file.readAsBytes(), original);
      expect(await _draftFile(file).exists(), isFalse);
      final pending = File('${_draftFile(file).path}.json');
      expect(await pending.exists(), isFalse);
      expect(await session.commit(), isNull);
      await _expectFiles(file);

      final referencedIds = {
        for (final task in project.tasks)
          for (final link in task.links) link.id,
      };
      final target = project.tasks.firstWhere(
        (task) =>
            !task.summary &&
            task.uid != null &&
            !referencedIds.contains(task.id),
      );
      final preview = await session.applyTask(
        MppTaskChange(operation: MppTaskOperation.delete, uid: target.uid),
      );
      expect(
        preview.project.tasks.any((task) => task.uid == target.uid),
        isFalse,
      );
      expect(await file.readAsBytes(), original);
      expect(session.hasUnsavedChanges, isTrue);
      expect(await pending.exists(), isTrue);
      final committed = (await session.commit())!;
      final bytes = await _expectSavedBytes(file, committed, original);
      await _expectFiles(file);
      final reopened = await ProjectImporter.read(bytes, name);
      expect(reopened.tasks.any((task) => task.uid == target.uid), isFalse);
    },
    skip: licensedSkip,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

String _fixturePath(String variable) {
  final path = Platform.environment[variable]?.trim();
  return path == null || path.isEmpty ? '' : File(path).absolute.path;
}

Future<Directory> _tempDirectory() async {
  final temp = await Directory.systemTemp.createTemp(
    'projectviewer-write-test-',
  );
  addTearDown(() => temp.delete(recursive: true));
  return temp;
}

Future<Uint8List> _expectSavedBytes(
  File file,
  MppSaveResult result,
  Uint8List previous,
) async {
  final bytes = await file.readAsBytes();
  expect(result.sizeBytes, bytes.length);
  expect(bytes, isNot(equals(previous)));
  return bytes;
}

File _draftFile(File file) => File(
  p.join(file.parent.path, '.${p.basename(file.path)}.projectviewer-draft'),
);

Future<Uint8List> _expectStagedDraft(
  File file,
  MppSaveResult result,
  Uint8List previous,
) async {
  final draft = _draftFile(file);
  expect(await draft.exists(), isTrue);
  final names = await file.parent
      .list(followLinks: false)
      .map((entry) => p.basename(entry.path))
      .toList();
  expect(names, containsAll([p.basename(file.path), p.basename(draft.path)]));
  expect(
    names.where(
      (name) =>
          name.startsWith('.projectviewer-mpp-') || name.endsWith('.part'),
    ),
    isEmpty,
  );
  final draftBytes = await draft.readAsBytes();
  expect(result.sizeBytes, draftBytes.length);
  expect(draftBytes, isNot(equals(previous)));
  return draftBytes;
}

Future<void> _expectFiles(File file, {File? existingBackup}) async {
  expect(
    await file.parent
        .list(followLinks: false)
        .map((entry) => p.basename(entry.path))
        .toList(),
    unorderedEquals([
      p.basename(file.path),
      if (existingBackup != null) p.basename(existingBackup.path),
    ]),
    reason: 'no new backup or staging directory should remain next to the MPP',
  );
}

Future<MppWriterConfiguration> _nonAsposeFiles(Directory directory) async {
  final license = await File('${directory.path}/unlicensed.lic')
      .writeAsString('not an Aspose.Tasks license');
  return MppWriterConfiguration(
    jarPath: File('build/mpp-parser/projectviewer-mpp-parser.jar')
        .absolute
        .path,
    licensePath: license.absolute.path,
  );
}

Matcher _writeFailure(Matcher message) => throwsA(
  isA<MppWriteException>().having((error) => error.message, 'message', message),
);
