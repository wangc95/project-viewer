import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:project_viewer/services/recent_documents.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  RecentDocument document(String path, DateTime openedAt) => RecentDocument(
    path: path,
    name: path.split('/').last,
    openedAt: openedAt,
    sizeBytes: 2048,
    taskCount: 12,
    progress: 48,
    start: DateTime(2026, 1, 2),
    finish: DateTime(2026, 3, 4),
  );

  test('records newest documents first and updates an existing path', () async {
    final older = document('/projects/plan.xml', DateTime(2026, 1, 1));
    final newer = document('/projects/other.mpp', DateTime(2026, 2, 1));
    await RecentDocuments.record(older);
    await RecentDocuments.record(newer);
    await RecentDocuments.record(
      document('/projects/plan.xml', DateTime(2026, 3, 1)),
    );

    final documents = await RecentDocuments.load();
    expect(documents.map((item) => item.path), [
      '/projects/plan.xml',
      '/projects/other.mpp',
    ]);
    expect(documents.first.taskCount, 12);
    expect(documents.first.progress, 48);
  });

  test(
    'keeps an empty project in recent history without invented dates',
    () async {
      final empty = RecentDocument(
        path: '/projects/empty.mpp',
        name: 'empty.mpp',
        openedAt: DateTime(2026, 6, 1),
        sizeBytes: 4096,
        taskCount: 0,
        progress: 0,
        start: null,
        finish: null,
      );
      await RecentDocuments.record(empty);
      final reloaded = (await RecentDocuments.load()).single;
      expect(reloaded.path, empty.path);
      expect(reloaded.taskCount, 0);
      expect(reloaded.start, isNull);
      expect(reloaded.finish, isNull);
    },
  );

  test('keeps only the configured number of recent documents', () async {
    for (var i = 0; i < RecentDocuments.limit + 2; i++) {
      await RecentDocuments.record(
        document(
          '/projects/$i.xml',
          DateTime(2026, 1, 1).add(Duration(days: i)),
        ),
      );
    }

    final documents = await RecentDocuments.load();
    expect(documents, hasLength(RecentDocuments.limit));
    expect(documents.first.path, '/projects/${RecentDocuments.limit + 1}.xml');
  });
}
