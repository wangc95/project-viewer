import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class RecentDocument {
  const RecentDocument({
    required this.path,
    required this.name,
    required this.openedAt,
    required this.sizeBytes,
    required this.taskCount,
    required this.progress,
    required this.start,
    required this.finish,
  });

  final String path;
  final String name;
  final DateTime openedAt;
  final int sizeBytes;
  final int taskCount;
  final int progress;
  final DateTime? start, finish;

  Map<String, Object> toJson() => {
    'path': path,
    'name': name,
    'openedAt': openedAt.toIso8601String(),
    'sizeBytes': sizeBytes,
    'taskCount': taskCount,
    'progress': progress,
    if (start != null) 'start': start!.toIso8601String(),
    if (finish != null) 'finish': finish!.toIso8601String(),
  };

  factory RecentDocument.fromJson(Map<String, dynamic> json) => RecentDocument(
    path: json['path'] as String,
    name: json['name'] as String,
    openedAt: DateTime.parse(json['openedAt'] as String),
    sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
    taskCount: (json['taskCount'] as num?)?.toInt() ?? 0,
    progress: (json['progress'] as num?)?.toInt() ?? 0,
    start: DateTime.tryParse(json['start'] as String? ?? ''),
    finish: DateTime.tryParse(json['finish'] as String? ?? ''),
  );
}

abstract final class RecentDocuments {
  static const _key = 'recent_documents_v1';
  static const limit = 8;

  static Future<List<RecentDocument>> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_key);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final documents = list
          .whereType<Map<String, dynamic>>()
          .map(RecentDocument.fromJson)
          .toList();
      documents.sort((a, b) => b.openedAt.compareTo(a.openedAt));
      return documents.take(limit).toList(growable: false);
    } on Object {
      await preferences.remove(_key);
      return const [];
    }
  }

  static Future<List<RecentDocument>> record(RecentDocument document) async {
    final preferences = await SharedPreferences.getInstance();
    final documents = await load();
    final updated = [
      document,
      ...documents.where((item) => item.path != document.path),
    ].take(limit).toList(growable: false);
    await preferences.setString(
      _key,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
    return updated;
  }
}
