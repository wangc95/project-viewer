enum MppTaskOperation { add, edit, delete }

enum MppTaskKind { ordinary, summary }

class MppResourceChoice {
  const MppResourceChoice.existing(int this.uid) : name = null;
  const MppResourceChoice.newResource(String this.name) : uid = null;

  final int? uid;
  final String? name;

  Map<String, Object> toJson() => {'uid': ?uid, 'name': ?name};
}

class MppPredecessorChoice {
  const MppPredecessorChoice({
    required this.uid,
    this.type,
    this.lag,
    this.lagUnit,
  });

  final int uid;
  final String? type, lagUnit;
  final double? lag;

  Map<String, Object> toJson() => {
    'uid': uid,
    'type': ?type,
    'lag': ?lag,
    'lagUnit': ?lagUnit,
  };
}

/// A task mutation addressed by its internal MPP UniqueID, not its row ID.
class MppTaskChange {
  const MppTaskChange({
    required this.operation,
    this.uid,
    this.name,
    this.start,
    this.finish,
    this.progress,
    this.notes,
    this.fontColor,
    this.backgroundColor,
    this.kind,
    this.parentUid,
    this.resources,
    this.predecessors,
    this.childUid,
    this.child,
  });

  final MppTaskOperation operation;
  final int? uid, progress;
  final String? name, notes;
  // Null leaves the color unchanged; empty string clears it; #RRGGBB sets it.
  final String? fontColor, backgroundColor;
  final DateTime? start, finish;
  final MppTaskKind? kind;
  // Null leaves the parent unchanged; zero explicitly means project level.
  final int? parentUid;
  // Null leaves a collection unchanged; an empty collection clears it.
  final List<MppResourceChoice>? resources;
  final List<MppPredecessorChoice>? predecessors;
  final int? childUid;
  final MppTaskChange? child;

  bool get hasChanges =>
      operation != MppTaskOperation.edit ||
      name != null ||
      start != null ||
      finish != null ||
      progress != null ||
      notes != null ||
      fontColor != null ||
      backgroundColor != null ||
      parentUid != null ||
      resources != null ||
      predecessors != null;

  Map<String, Object> toJson() => {
    'operation': operation.name,
    'uid': ?uid,
    'name': ?name,
    if (start != null) 'start': _day(start!),
    if (finish != null) 'finish': _day(finish!),
    'progress': ?progress,
    'notes': ?notes,
    'fontColor': ?fontColor,
    'backgroundColor': ?backgroundColor,
    'kind': ?kind?.name,
    'parentUid': ?parentUid,
    'resources': ?resources?.map((choice) => choice.toJson()).toList(),
    'predecessors': ?predecessors?.map((choice) => choice.toJson()).toList(),
    'childUid': ?childUid,
    'child': ?child?.toJson(),
  };

  static String _day(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}
