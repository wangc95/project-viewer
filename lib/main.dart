import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'models/project.dart';
import 'services/project_importer.dart';
import 'services/recent_documents.dart';
import 'services/recent_file_stub.dart'
    if (dart.library.io) 'services/recent_file_io.dart'
    as recent_file;
import 'screens/welcome_screen.dart';
import 'screens/workspace_screen.dart';
import 'widgets/design_system.dart';
import 'widgets/window_controls.dart';

void main() => runApp(const ProjectViewerApp());

class ProjectViewerApp extends StatelessWidget {
  const ProjectViewerApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ProjectViewer · Microsoft Project 文件查看器',
    debugShowCheckedModeBanner: false,
    theme: lensTheme(),
    home: const ProjectHome(),
  );
}

class ProjectHome extends StatefulWidget {
  const ProjectHome({super.key});
  @override
  State<ProjectHome> createState() => _ProjectHomeState();
}

class _ProjectHomeState extends State<ProjectHome> {
  Project? project;
  bool busy = false;
  List<RecentDocument> recentDocuments = const [];

  @override
  void initState() {
    super.initState();
    _loadRecentDocuments();
  }

  Future<void> _loadRecentDocuments() async {
    try {
      final documents = await RecentDocuments.load();
      if (mounted && recentDocuments.isEmpty) {
        setState(() => recentDocuments = documents);
      }
    } catch (_) {
      // Recent history is optional; file opening remains available without it.
    }
  }

  Future<void> pickFile() async {
    if (busy) return;
    try {
      final result = await FilePicker.pickFile(
        dialogTitle: '打开 Microsoft Project 文件',
        type: FileType.custom,
        allowedExtensions: ['xml', 'mpp', 'mpt'],
      );
      if (!mounted || result == null) return;
      final file = result;
      final fileLength = await file.length() ?? 0;
      if (!mounted) return;
      if (fileLength > 200 * 1024 * 1024) {
        showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
        return;
      }
      final bytes = await file.readAsBytes();
      await openBytes(bytes, file.name, sourcePath: file.path);
    } catch (_) {
      if (mounted) {
        showInformation(context, '无法打开文件', '文件选择器未能读取此文件，请尝试将文件拖拽到欢迎页。');
      }
    }
  }

  Future<void> _openRecent(RecentDocument document) async {
    if (busy) return;
    try {
      final bytes = await recent_file.readRecentFile(document.path);
      await openBytes(bytes, document.name, sourcePath: document.path);
    } catch (_) {
      if (mounted) {
        showInformation(
          context,
          '无法重新打开文件',
          '文件可能已被移动或删除，请从原位置重新选择。\n\n${document.path}',
        );
      }
    }
  }

  Future<void> openBytes(
    Uint8List bytes,
    String name, {
    String? sourcePath,
  }) async {
    if (busy) return;
    if (bytes.length > 200 * 1024 * 1024) {
      showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
      return;
    }
    setState(() => busy = true);
    try {
      final parsed = await ProjectImporter.read(bytes, name);
      if (!mounted) return;
      setState(() => project = parsed);
      if (sourcePath != null && sourcePath.isNotEmpty && !parsed.isDemo) {
        try {
          final documents = await RecentDocuments.record(
            RecentDocument(
              path: sourcePath,
              name: parsed.name,
              openedAt: DateTime.now(),
              sizeBytes: bytes.length,
              taskCount: parsed.tasks.length,
              progress: parsed.progress,
              start: parsed.start,
              finish: parsed.finish,
            ),
          );
          if (mounted && recentDocuments.isEmpty) {
            setState(() => recentDocuments = documents);
          }
        } catch (_) {
          // Persistence failure must not prevent viewing the successfully parsed file.
        }
      }
      if (parsed.skippedTasks > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已读取 ${parsed.tasks.length} 条任务；${parsed.skippedTasks} 条没有有效日期的任务未显示。',
            ),
          ),
        );
      }
    } on ProjectImportException catch (error) {
      if (mounted) showInformation(context, '无法打开项目', error.message);
    } on FormatException catch (error) {
      if (mounted) {
        showInformation(
          context,
          '项目文件无效',
          '无法读取此项目。请确认文件完整且格式正确。\n\n${error.message.length > 180 ? error.message.substring(0, 180) : error.message}',
        );
      }
    } catch (_) {
      if (mounted) {
        showInformation(context, '读取失败', '未能解析此项目文件，请确认文件完整或重新保存项目。');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: project == null
        ? WelcomeScreen(
            busy: busy,
            showWindowControls: hasCustomWindowControls,
            onPick: pickFile,
            onDrop: (bytes, name) => openBytes(bytes, name),
            onDropWithPath: (bytes, name, path) =>
                openBytes(bytes, name, sourcePath: path),
            recentDocuments: recentDocuments,
            onOpenRecent: _openRecent,
            onOpenDemo: () {
              if (!busy) setState(() => project = Project.demo());
            },
          )
        : WorkspaceScreen(
            key: ObjectKey(project),
            project: project!,
            onHome: () => setState(() => project = null),
            onPick: pickFile,
            showWindowControls: hasCustomWindowControls,
          ),
  );
}
