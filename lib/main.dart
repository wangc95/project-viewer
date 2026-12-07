import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'models/project.dart';
import 'services/app_updates.dart';
import 'services/desktop_files.dart';
import 'services/project_importer.dart';
import 'services/recent_documents.dart';
import 'services/recent_file_stub.dart'
    if (dart.library.io) 'services/recent_file_io.dart'
    as recent_file;
import 'screens/welcome_screen.dart';
import 'screens/workspace_screen.dart';
import 'widgets/design_system.dart';
import 'widgets/window_controls.dart';

void main(List<String> arguments) =>
    runApp(ProjectViewerApp(initialPaths: arguments));

class ProjectViewerApp extends StatefulWidget {
  const ProjectViewerApp({
    super.key,
    this.initialPaths = const [],
    this.updateController,
  });
  final List<String> initialPaths;
  final UpdateController? updateController;
  @override
  State<ProjectViewerApp> createState() => _ProjectViewerAppState();
}

class _ProjectViewerAppState extends State<ProjectViewerApp> {
  ThemeMode themeMode = ThemeMode.system;
  late final _lightTheme = lensTheme(includeProjectFonts: false);
  late final _darkTheme = lensTheme(
    includeProjectFonts: false,
    brightness: Brightness.dark,
  );

  void cycleTheme() => setState(() {
    themeMode = switch (themeMode) {
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
      ThemeMode.system => ThemeMode.light,
    };
  });

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ProjectViewer · Microsoft Project 文件查看器',
    debugShowCheckedModeBanner: false,
    theme: _lightTheme,
    darkTheme: _darkTheme,
    themeMode: themeMode,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('en', 'US'), Locale('zh', 'CN')],
    builder: (context, child) => WindowFrame(child: child!),
    home: ProjectHome(
      initialPaths: widget.initialPaths,
      updateController: widget.updateController,
      themeMode: themeMode,
      onCycleTheme: cycleTheme,
    ),
  );
}

class ProjectHome extends StatefulWidget {
  const ProjectHome({
    super.key,
    this.initialPaths = const [],
    this.themeMode = ThemeMode.system,
    this.onCycleTheme,
    this.updateController,
  });
  final List<String> initialPaths;
  final ThemeMode themeMode;
  final VoidCallback? onCycleTheme;
  final UpdateController? updateController;
  @override
  State<ProjectHome> createState() => _ProjectHomeState();
}

class _ProjectHomeState extends State<ProjectHome> {
  Project? project;
  bool busy = false;
  List<RecentDocument> recentDocuments = const [];
  final _desktopFiles = DesktopFiles();
  late final _documentTheme = lensTheme();
  late final _darkDocumentTheme = lensTheme(brightness: Brightness.dark);
  Future<void> _pendingOpens = Future<void>.value();
  late UpdateController _updates;

  @override
  void initState() {
    super.initState();
    _updates = widget.updateController ?? UpdateController();
    // History and file I/O should not compete with the welcome page's first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_updates.initialize());
      unawaited(_afterFirstFrame());
    });
  }

  @override
  void didUpdateWidget(covariant ProjectHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.updateController != widget.updateController) {
      if (oldWidget.updateController == null) _updates.dispose();
      _updates = widget.updateController ?? UpdateController();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_updates.initialize());
      });
    }
  }

  Future<void> _checkForUpdates() async {
    if (_updates.busy || !_updates.supported) return;
    final updates = _updates;
    await updates.check();
    if (!mounted || updates != _updates) return;
    if (updates.stage == UpdateStage.idle) {
      showInformation(context, '检查更新', '当前已是最新版本。');
    } else if (updates.stage == UpdateStage.error) {
      showInformation(context, '检查更新失败', updates.message ?? '暂时无法检查更新，请稍后重试。');
    }
  }

  Future<void> _afterFirstFrame() async {
    // A post-frame callback runs after layout, while the raster thread may
    // still be drawing. Wait for rasterization before loading document fonts.
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (!mounted) return;
    unawaited(_loadRecentDocuments());
    unawaited(_listenForFiles());
  }

  @override
  void dispose() {
    if (widget.updateController == null) _updates.dispose();
    _desktopFiles.dispose();
    super.dispose();
  }

  Future<void> _listenForFiles() async {
    final paths = await _desktopFiles.listen(_queueFiles);
    if (mounted) await _queueFiles([...widget.initialPaths, ...paths]);
  }

  Future<void> _queueFiles(List<String> paths) {
    _pendingOpens = _pendingOpens.then((_) async {
      for (final path in paths) {
        if (!mounted) return;
        await _openPath(path);
      }
    });
    return _pendingOpens;
  }

  Future<void> _openPath(String path) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final localPath = path.startsWith('file:')
          ? Uri.parse(path).toFilePath()
          : path;
      final bytes = await recent_file.readRecentFile(localPath);
      if (!mounted) return;
      setState(() => busy = false);
      await openBytes(
        bytes,
        localPath.split(RegExp(r'[/\\]')).last,
        sourcePath: localPath,
      );
    } on ProjectImportException catch (error) {
      if (mounted) showInformation(context, '无法打开项目', error.message);
    } catch (_) {
      if (mounted) {
        showInformation(context, '无法打开文件', '文件可能已被移动、删除或无法读取。\n\n$path');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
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

  Future<void> _openRecent(RecentDocument document) => _openPath(document.path);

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
          if (mounted) {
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
  Widget build(BuildContext context) => Theme(
    // Only project data needs the complete CJK fonts. Keep them off the
    // first-frame path while retaining every glyph for arbitrary file content.
    data: project != null || recentDocuments.isNotEmpty
        ? Theme.of(context).brightness == Brightness.dark
              ? _darkDocumentTheme
              : _documentTheme
        : Theme.of(context),
    child: Scaffold(
      body: project == null
          ? WelcomeScreen(
              updateController: _updates,
              onCheckForUpdates: () => unawaited(_checkForUpdates()),
              onInstallUpdate: () => unawaited(_updates.install()),
              busy: busy,
              showWindowControls: hasCustomWindowControls,
              themeMode: widget.themeMode,
              onCycleTheme: widget.onCycleTheme,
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
              themeMode: widget.themeMode,
              onCycleTheme: widget.onCycleTheme,
            ),
    ),
  );
}
