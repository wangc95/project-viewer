enum MppResourceOperation { add, edit, delete }

/// A resource mutation addressed by its internal MPP UniqueID.
class MppResourceChange {
  const MppResourceChange({
    required this.operation,
    this.uids = const [],
    this.name,
    this.type,
    this.group,
    this.maxUnits,
    this.standardRate,
    this.rateUnit,
  });

  final MppResourceOperation operation;
  final List<int> uids;
  final String? name, type, group, rateUnit;
  final double? maxUnits, standardRate;

  Map<String, Object> toJson() => {
    'scope': 'resource',
    'operation': operation.name,
    'uids': uids,
    'name': ?name,
    'type': ?type,
    'group': ?group,
    'maxUnits': ?maxUnits,
    'standardRate': ?standardRate,
    'rateUnit': ?rateUnit,
  };
}
