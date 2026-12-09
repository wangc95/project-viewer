import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/project.dart';
import 'package:project_viewer/models/resource_usage.dart';

DateTime date(int year, int month, int day) => DateTime(year, month, day);

ProjectTask task(int uid, String name, DateTime start, DateTime finish) =>
    ProjectTask(uid: uid, id: uid, name: name, start: start, finish: finish);

void main() {
  group('ResourceUsage', () {
    test('groups by UID instead of resource name and links task by UID', () {
      final project = Project(
        name: 'uids',
        tasks: [task(11, 'Task A', date(2025, 1, 6), date(2025, 1, 7))],
        resources: const [
          ProjectResource(uid: 1, id: 1, name: 'Alex'),
          ProjectResource(uid: 2, id: 2, name: 'Alex'),
        ],
        assignments: const [
          ProjectAssignment(resourceUid: 1, taskUid: 11, workHours: 3),
          ProjectAssignment(resourceUid: 2, taskUid: 11, workHours: 4),
        ],
      );
      final usage = ResourceUsage(project);

      expect(usage.rows, hasLength(2));
      expect(usage.rows.map((row) => row.resource.uid), [1, 2]);
      expect(usage.rows.map((row) => row.workHours), [3, 4]);
      expect(usage.rows.first.tasks.single.name, 'Task A');
    });

    test('distributes period work proportionally across exclusive buckets', () {
      final project = Project(
        name: 'periods',
        tasks: [task(1, 'Task', date(2025, 1, 6), date(2025, 1, 8))],
        resources: const [
          ProjectResource(uid: 1, id: 1, name: 'Worker', maxUnits: 100),
        ],
        assignments: [
          ProjectAssignment(
            resourceUid: 1,
            taskUid: 1,
            workHours: 24,
            start: date(2025, 1, 6),
            finish: date(2025, 1, 9),
            periods: [
              ProjectWorkPeriod(
                start: date(2025, 1, 6),
                finish: date(2025, 1, 9),
                workHours: 24,
              ),
            ],
          ),
        ],
      );
      final usage = ResourceUsage(project);
      final buckets = usage.buckets(ResourceScale.day);
      final cells = usage.rows.single.cells(buckets);

      expect(buckets, hasLength(3));
      expect(buckets.last.finish, date(2025, 1, 9));
      expect(cells.map((cell) => cell.workHours), [8, 8, 8]);
      expect(cells.map((cell) => cell.capacityHours), [8, 8, 8]);
      expect(cells.map((cell) => cell.load), [100, 100, 100]);
      expect(cells.every((cell) => cell.estimatedCapacity), isTrue);
    });

    test(
      'uses imported capacity and excludes material resources from work load',
      () {
        final project = Project(
          name: 'capacity',
          tasks: [task(1, 'Task', date(2025, 1, 6), date(2025, 1, 7))],
          resources: const [
            ProjectResource(uid: 1, id: 1, name: 'Worker', maxUnits: 100),
            ProjectResource(
              uid: 2,
              id: 2,
              name: 'Steel',
              type: 'material',
              maxUnits: 100,
            ),
          ],
          assignments: [
            ProjectAssignment(
              resourceUid: 1,
              taskUid: 1,
              start: date(2025, 1, 6),
              finish: date(2025, 1, 7),
              periods: [
                ProjectWorkPeriod(
                  start: date(2025, 1, 6),
                  finish: date(2025, 1, 7),
                  workHours: 6,
                  capacityHours: 10,
                ),
              ],
            ),
            ProjectAssignment(
              resourceUid: 2,
              taskUid: 1,
              start: date(2025, 1, 6),
              finish: date(2025, 1, 7),
              periods: [
                ProjectWorkPeriod(
                  start: date(2025, 1, 6),
                  finish: date(2025, 1, 7),
                  workHours: 6,
                  capacityHours: 10,
                ),
              ],
            ),
          ],
        );
        final usage = ResourceUsage(project);
        final buckets = usage.buckets(ResourceScale.day);
        final worker = usage.rows
            .firstWhere((row) => row.resource.uid == 1)
            .cells(buckets)
            .single;
        final material = usage.rows
            .firstWhere((row) => row.resource.uid == 2)
            .cells(buckets)
            .single;

        expect(worker.capacityHours, 10);
        expect(worker.estimatedCapacity, isFalse);
        expect(worker.load, 60);
        expect(material.capacityHours, isNull);
        expect(material.load, isNull);
        expect(material.overloaded, isFalse);
      },
    );

    test('keeps missing period coverage unknown but preserves known zero', () {
      final project = Project(
        name: 'missing',
        tasks: [task(1, 'Task', date(2025, 1, 6), date(2025, 1, 6))],
        resources: const [
          ProjectResource(uid: 1, id: 1, name: 'Unknown'),
          ProjectResource(uid: 2, id: 2, name: 'Zero'),
        ],
        assignments: [
          ProjectAssignment(
            resourceUid: 1,
            taskUid: 1,
            workHours: 5,
            start: DateTime(2025, 1, 6),
            finish: DateTime(2025, 1, 7),
          ),
          ProjectAssignment(
            resourceUid: 2,
            taskUid: 1,
            workHours: 0,
            start: DateTime(2025, 1, 6),
            finish: DateTime(2025, 1, 7),
          ),
        ],
      );
      final usage = ResourceUsage(project);
      final buckets = usage.buckets(ResourceScale.day);
      final unknown = usage.rows
          .firstWhere((row) => row.resource.uid == 1)
          .cells(buckets)
          .single;
      final zero = usage.rows
          .firstWhere((row) => row.resource.uid == 2)
          .cells(buckets)
          .single;

      expect(unknown.workHours, isNull);
      expect(unknown.hasMissingPeriods, isTrue);
      expect(zero.workHours, 0);
      expect(zero.hasMissingPeriods, isFalse);
    });

    test('finds peak overload beyond the first 400 days', () {
      final start = date(2024, 1, 1);
      final lateStart = start.add(const Duration(days: 500));
      final lateFinish = lateStart.add(const Duration(days: 1));
      final project = Project(
        name: 'long',
        tasks: [task(1, 'Long task', start, lateFinish)],
        resources: const [
          ProjectResource(uid: 1, id: 1, name: 'Worker', maxUnits: 100),
        ],
        assignments: [
          ProjectAssignment(
            resourceUid: 1,
            taskUid: 1,
            workHours: 9,
            start: lateStart,
            finish: lateFinish,
            periods: [
              ProjectWorkPeriod(
                start: lateStart,
                finish: lateFinish,
                workHours: 9,
              ),
            ],
          ),
        ],
      );

      final usage = ResourceUsage(project);
      expect(usage.rows.single.peakLoad, 112.5);
      expect(usage.rows.single.overloaded, isTrue);
      expect(
        usage.buckets(ResourceScale.day, offset: 400, limit: 2),
        hasLength(2),
      );
    });

    test(
      'keeps partial totals visible and exports escaped localized CSV metadata',
      () {
        final project = Project(
          name: 'csv',
          tasks: [task(1, 'Task', date(2025, 1, 6), date(2025, 1, 7))],
          resources: const [
            ProjectResource(
              uid: 1,
              id: 1,
              name: 'A, "B"\nC',
              type: 'work',
              maxUnits: 75,
              standardRate: 12.5,
              rateUnit: 'h',
            ),
          ],
          assignments: const [
            ProjectAssignment(
              resourceUid: 1,
              taskUid: 1,
              workHours: 2,
              cost: 5,
            ),
            ProjectAssignment(resourceUid: 1, taskUid: 2),
          ],
        );
        final usage = ResourceUsage(project);
        final csv = resourceCsv(usage.rows);

        expect(usage.rows.single.workHours, isNull);
        expect(usage.rows.single.workHoursPartial, isTrue);
        expect(usage.rows.single.costPartial, isTrue);
        expect(usage.workHours, isNull);
        expect(usage.workHoursPartial, isTrue);
        expect(csv, startsWith('\uFEFF'));
        expect(csv, contains('最大单位(%)'));
        expect(csv, contains('费率单位'));
        expect(csv, contains('工时部分数据'));
        expect(csv, contains('"A, ""B""\nC"'));
      },
    );

    test('legacy task resource names get distinct stable negative IDs without metrics', () {
      final project = Project(
        name: 'legacy',
        tasks: [
          ProjectTask(
            id: 1,
            name: 'One',
            start: date(2025, 1, 6),
            finish: date(2025, 1, 7),
            resource: 'Same',
          ),
          ProjectTask(
            id: 2,
            name: 'Two',
            start: date(2025, 1, 6),
            finish: date(2025, 1, 7),
            resource: 'Same',
          ),
        ],
      );
      final row = ResourceUsage(project).rows.single;
      expect(row.resource.uid, lessThan(0));
      expect(row.tasks, hasLength(2));
      expect(row.workHours, isNull);
      expect(row.cost, isNull);
      expect(row.peakLoad, isNull);
    });
  });
}
