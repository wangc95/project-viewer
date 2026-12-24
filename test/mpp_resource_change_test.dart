import 'package:flutter_test/flutter_test.dart';
import 'package:project_viewer/models/mpp_resource_change.dart';

void main() {
  test('resource mutations serialize only the requested fields', () {
    const add = MppResourceChange(
      operation: MppResourceOperation.add,
      name: '施工人员',
      type: 'work',
      maxUnits: 100,
      standardRate: 85,
      rateUnit: 'h',
    );
    expect(add.toJson(), {
      'scope': 'resource',
      'operation': 'add',
      'uids': const <int>[],
      'name': '施工人员',
      'type': 'work',
      'maxUnits': 100.0,
      'standardRate': 85.0,
      'rateUnit': 'h',
    });

    const remove = MppResourceChange(
      operation: MppResourceOperation.delete,
      uids: [21, 22],
    );
    expect(remove.toJson(), {
      'scope': 'resource',
      'operation': 'delete',
      'uids': [21, 22],
    });
  });
}
