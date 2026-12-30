import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show AppExitResponse;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';

import 'models/mpp_resource_change.dart';
import 'models/mpp_task_change.dart';
import 'models/project.dart';
import 'services/app_updates.dart';
import 'services/desktop_files.dart';
import 'services/local_file_picker.dart';
import 'services/mpp_edit_session.dart';
import 'services/mpp_writer_settings.dart';
import 'services/project_importer.dart';
import 'services/theme_settings.dart';
import 'services/recent_documents.dart';
import 'services/recent_file_stub.dart'
    if (dart.library.io) 'services/recent_file_io.dart'
    as recent_file;
import 'screens/welcome_screen.dart';
import 'screens/workspace_screen.dart';
import 'widgets/design_system.dart';
import 'widgets/mpp_writer_settings_dialog.dart';
import 'widgets/unsaved_changes_dialog.dart';
import 'widgets/update_prompt_dialog.dart';
import 'widgets/window_controls.dart';

String _mppFingerprint(Uint8List bytes) => sha256.convert(bytes).toString();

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
  bool _themeTouched = false;
  Future<void> _pendingThemeSave = Future<void>.value();
  late final _lightTheme = lensTheme(includeProjectFonts: false);
  late final _darkTheme = lensTheme(
    includeProjectFonts: false,
    brightness: Brightness.dark,
  );

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final saved = await ThemeSettings.load();
    if (!mounted || _themeTouched || saved == themeMode) return;
    setState(() => themeMode = saved);
  }

  void cycleTheme() {
    _themeTouched = true;
    setState(() {
      themeMode = switch (themeMode) {
        ThemeMode.light => ThemeMode.dark,
        ThemeMode.dark => ThemeMode.system,
        ThemeMode.system => ThemeMode.light,
      };
    });
    final mode = themeMode;
    _pendingThemeSave = _pendingThemeSave.then((_) => ThemeSettings.save(mode));
  }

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

class _ProjectHomeState extends State<ProjectHome> with WidgetsBindingObserver {
  Project? project;
  Object? _documentId;
  String? _sourcePath, _writeHint;
  MppEditSession? _editSession;
  Completer<void>? _projectModalClosed;
  bool _savingTask = false, _savingDocument = false;
  bool _hasUnsavedChanges = false;
  bool busy = false;
  List<RecentDocument> recentDocuments = const [];
  final _desktopFiles = DesktopFiles();
  late final _documentTheme = lensTheme();
  late final _darkDocumentTheme = lensTheme(brightness: Brightness.dark);
  Future<void> _pendingOpens = Future<void>.value();
  late UpdateController _updates;
  bool _updatePromptOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updates = widget.updateController ?? UpdateController();
    // History and file I/O should not compete with the welcome page's first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_startUpdates());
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
        if (mounted) unawaited(_startUpdates());
      });
    }
  }

  Future<void> _startUpdates() async {
    final updates = _updates;
    await updates.initialize();
    if (!mounted || updates != _updates) return;
    // The startup check stays silent unless a prompt is warranted.
    await _promptUpdate();
  }

  /// Shows the update prompt for the current release, unless the user already
  /// dismissed it or skipped this version. The startup prompt waits for the
  /// welcome page; a manual request may open over the workspace.
  Future<void> _promptUpdate({bool manual = false}) async {
    final updates = _updates;
    final release = updates.release;
    if (!mounted || release == null || _updatePromptOpen) return;
    if (!manual && (!updates.promptsUpdate || project != null || busy)) return;
    if (updates.stage == UpdateStage.downloading ||
        updates.stage == UpdateStage.installing) {
      return;
    }
    _updatePromptOpen = true;
    try {
      await showUpdatePrompt(
        context: context,
        controller: updates,
        release: release,
      );
    } finally {
      _updatePromptOpen = false;
    }
  }

  Future<void> _checkForUpdates() async {
    if (_updates.busy || !_updates.supported) return;
    final updates = _updates;
    await updates.check();
    if (!mounted || updates != _updates) return;
    switch (updates.stage) {
      case UpdateStage.available:
        await _promptUpdate(manual: true);
      case UpdateStage.idle:
        showInformation(context, '检查更新', '当前已是最新版本。');
      case UpdateStage.error:
        showInformation(
          context,
          '检查更新失败',
          updates.message ?? '暂时无法检查更新，请稍后重试。',
        );
      default:
        break;
    }
  }

  Future<void> _afterFirstFrame() async {
    // A post-frame callback runs after layout, while the raster thread may
    // still be drawing. Wait for rasterization before loading document fonts.
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (!mounted) return;
    unawaited(_loadRecentDocuments());
    unawaited(_listenForFiles());
    unawaited(ProjectImporter.prewarmMpp());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.updateController == null) _updates.dispose();
    _desktopFiles.dispose();
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (!await _confirmCloseDocument()) return AppExitResponse.cancel;
    return AppExitResponse.exit;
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
    while (mounted && _projectModalClosed != null) {
      await _projectModalClosed!.future;
    }
    if (!mounted || busy) return;
    final localPath = path.startsWith('file:')
        ? Uri.parse(path).toFilePath()
        : path;
    final name = localPath.split(RegExp(r'[/\\]')).last;
    final ext = name.split('.').last.toLowerCase();
    if (ProjectImporter.supportsMpp && (ext == 'mpp' || ext == 'mpt')) {
      await _openMppPath(localPath, name);
      return;
    }
    setState(() => busy = true);
    try {
      final bytes = await recent_file.readRecentFile(localPath);
      if (!mounted) return;
      setState(() => busy = false);
      await openBytes(bytes, name, sourcePath: localPath);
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

  Future<void> _openMppPath(String localPath, String name) async {
    while (mounted && _projectModalClosed != null) {
      await _projectModalClosed!.future;
    }
    if (!mounted || busy) return;
    setState(() => busy = true);
    try {
      final size = await recent_file.localFileLength(localPath);
      if (!mounted) return;
      if (size == 0) {
        throw const ProjectImportException('文件为空，请选择有效项目文件。');
      }
      if (size > 200 * 1024 * 1024) {
        showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
        return;
      }
      final parsed = await ProjectImporter.readFile(localPath, name: name);
      if (!mounted) return;
      await _activateProject(
        parsed,
        sizeBytes: size,
        sourcePath: localPath,
        isMpp: name.toLowerCase().endsWith('.mpp'),
      );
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
        showInformation(context, '无法打开文件', '文件可能已被移动、删除或无法读取。\n\n$localPath');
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

  Future<void> _showWriterSettings() async {
    if (busy || project != null || _projectModalClosed != null) return;
    setState(() => _onProjectModalChanged(true));
    try {
      final settings = await MppWriterSettings.load();
      if (!mounted) return;
      await showMppWriterSettingsDialog(
        context: context,
        initial: settings,
        onSave: MppWriterSettings.save,
      );
    } on MppWriterSettingsException catch (error) {
      if (mounted) showInformation(context, '无法打开设置', error.message);
    } finally {
      if (mounted) {
        setState(() => _onProjectModalChanged(false));
      } else {
        _onProjectModalChanged(false);
      }
    }
  }

  Future<void> pickFile() async {
    if (busy || _projectModalClosed != null) return;
    try {
      final result = await pickLocalFile(
        dialogTitle: '打开 Microsoft Project 文件',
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
      final path = file.path;
      final ext = file.name.split('.').last.toLowerCase();
      if (ProjectImporter.supportsMpp &&
          path != null &&
          path.isNotEmpty &&
          (ext == 'mpp' || ext == 'mpt')) {
        await _openMppPath(path, file.name);
        return;
      }
      final bytes = await file.readAsBytes();
      await openBytes(bytes, file.name, sourcePath: path);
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
    while (mounted && _projectModalClosed != null) {
      await _projectModalClosed!.future;
    }
    if (!mounted || busy) return;
    if (bytes.length > 200 * 1024 * 1024) {
      showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
      return;
    }
    setState(() => busy = true);
    try {
      final parsed = await ProjectImporter.read(bytes, name);
      if (!mounted) return;
      await _activateProject(
        parsed,
        sizeBytes: bytes.length,
        sourcePath: sourcePath,
        bytes: bytes,
        isMpp: name.toLowerCase().endsWith('.mpp'),
      );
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

  Future<void> _activateProject(
    Project parsed, {
    required int sizeBytes,
    required bool isMpp,
    String? sourcePath,
    Uint8List? bytes,
  }) async {
    if (project != null && !await _confirmCloseDocument()) return;
    if (!mounted) return;
    await _editSession?.discard();
    if (!mounted) return;
    final documentId = Object();
    final hasPath = sourcePath != null && sourcePath.isNotEmpty;
    final initialHint = isMpp
        ? (hasPath ? '正在检查写回权限…' : '无法获取原文件路径，请从桌面版打开本地 MPP 文件。')
        : null;
    setState(() {
      project = parsed;
      _documentId = documentId;
      _sourcePath = sourcePath;
      _editSession = null;
      _writeHint = initialHint;
      _hasUnsavedChanges = false;
      _savingDocument = false;
    });
    if (hasPath && !parsed.isDemo) {
      await _recordRecent(sourcePath, parsed, sizeBytes);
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
    if (isMpp && hasPath) {
      unawaited(
        _probeEditSession(
          documentId: documentId,
          sourcePath: sourcePath,
          parsed: parsed,
          bytes: bytes,
        ),
      );
    }
  }

  Future<void> _probeEditSession({
    required Object documentId,
    required String sourcePath,
    required Project parsed,
    Uint8List? bytes,
  }) async {
    MppEditSession? session;
    String? writeHint;
    try {
      final configuration = await MppWriterSettings.load();
      if (!mounted || !identical(_documentId, documentId)) return;
      // Fail fast on missing config or old MPP formats before hashing the file.
      if (parsed.mppFileType != 14 ||
          parsed.tasks.any((task) => task.uid == null)) {
        throw const MppWriteException('仅支持使用 Project 2010 及更新格式的 MPP 文件。');
      }
      if (configuration.isEmpty) {
        throw const MppWriteException(
          '请在欢迎页设置中配置 Aspose.Tasks for Java 的 JAR 和有效许可证后重新打开项目。',
        );
      }
      final validated = MppWriterConfiguration(
        jarPath: await validateMppWriterFile(
          configuration.jarPath,
          MppWriterFile.jar,
        ),
        licensePath: await validateMppWriterFile(
          configuration.licensePath,
          MppWriterFile.license,
        ),
      );
      if (!mounted || !identical(_documentId, documentId)) return;
      final digest = bytes != null
          ? await compute(_mppFingerprint, bytes)
          : await recent_file.localFileSha256(sourcePath);
      if (!mounted || !identical(_documentId, documentId)) return;
      session = await MppEditSession.open(
        sourcePath,
        parsed,
        digest,
        configuration: validated,
      );
    } on MppWriteException catch (error) {
      writeHint = error.message;
    } on MppWriterSettingsException catch (error) {
      writeHint = '${error.message}请在欢迎页设置中检查写入配置，然后重新打开项目。';
    } on ProjectImportException catch (error) {
      writeHint = error.message;
    } catch (_) {
      writeHint = '无法访问原文件或写入组件，请检查文件权限。';
    }
    if (!mounted || !identical(_documentId, documentId)) return;
    setState(() {
      _editSession = session;
      _writeHint = writeHint;
    });
  }

  Future<void> _recordRecent(String path, Project document, int size) async {
    try {
      final documents = await RecentDocuments.record(
        RecentDocument(
          path: path,
          name: document.name,
          openedAt: DateTime.now(),
          sizeBytes: size,
          taskCount: document.tasks.length,
          progress: document.progress,
          start: document.tasks.isEmpty ? null : document.start,
          finish: document.tasks.isEmpty ? null : document.finish,
        ),
      );
      if (mounted) setState(() => recentDocuments = documents);
    } catch (_) {
      // Recent history is optional, independent of an import or save.
    }
  }

  void _onProjectModalChanged(bool open) {
    if (open) {
      _projectModalClosed ??= Completer<void>();
    } else {
      final dialog = _projectModalClosed;
      _projectModalClosed = null;
      dialog?.complete();
    }
  }

  Future<MppSaveResult> _saveTask(MppTaskChange change) =>
      _saveMutation(() => _editSession!.applyTask(change));

  Future<MppSaveResult> _saveResource(MppResourceChange change) =>
      _saveMutation(() => _editSession!.applyResource(change));

  Future<MppSaveResult> _saveMutation(
    Future<MppSaveResult> Function() save,
  ) async {
    final session = _editSession;
    final path = _sourcePath;
    if (session == null ||
        path == null ||
        busy ||
        _savingTask ||
        _savingDocument) {
      throw const MppWriteException('当前项目不能保存修改。');
    }
    _savingTask = true;
    try {
      final result = await save();
      if (mounted) {
        setState(() {
          project = result.project;
          _hasUnsavedChanges = session.hasUnsavedChanges;
        });
      }
      return result;
    } finally {
      _savingTask = false;
    }
  }

  Future<String?> _commitDocument() async {
    final session = _editSession;
    final path = _sourcePath;
    if (session == null || path == null) return '当前项目不能保存修改。';
    if (_savingTask || _savingDocument) return '正在保存，请稍候。';
    if (!_hasUnsavedChanges) return null;
    setState(() => _savingDocument = true);
    try {
      final result = await session.commit();
      if (!mounted) return null;
      setState(() {
        if (result != null) project = result.project;
        _hasUnsavedChanges = false;
      });
      if (result != null) {
        await _recordRecent(path, result.project, result.sizeBytes);
      }
      return null;
    } on MppWriteException catch (error) {
      return error.message;
    } catch (_) {
      return '无法确认保存结果。请重新打开原文件检查；请勿直接重试。';
    } finally {
      if (mounted) {
        setState(() => _savingDocument = false);
      } else {
        _savingDocument = false;
      }
    }
  }

  Future<void> _discardDraft() async {
    await _editSession?.discard();
    _hasUnsavedChanges = false;
    if (mounted) setState(() {});
  }

  Future<bool> _confirmCloseDocument() async {
    final editing = _editSession;
    if (!_hasUnsavedChanges || editing == null) return true;
    if (_projectModalClosed != null) return false;
    final name = project?.name ?? '';
    _onProjectModalChanged(true);
    try {
      final result = await showUnsavedChangesDialog(
        context: context,
        name: name,
        onSave: _commitDocument,
      );
      if (!mounted) return false;
      switch (result?.choice) {
        case UnsavedChangesChoice.save:
          if (result?.error != null) {
            if (mounted) showInformation(context, '保存失败', result!.error!);
            return false;
          }
          return true;
        case UnsavedChangesChoice.discard:
          await _discardDraft();
          return true;
        case UnsavedChangesChoice.cancel:
        case null:
          return false;
      }
    } finally {
      _onProjectModalChanged(false);
    }
  }

  Future<void> _home() async {
    if (busy || _projectModalClosed != null) return;
    if (!await _confirmCloseDocument()) return;
    if (!mounted) return;
    await _editSession?.discard();
    if (!mounted) return;
    setState(() {
      project = null;
      _documentId = null;
      _sourcePath = null;
      _editSession = null;
      _writeHint = null;
      _hasUnsavedChanges = false;
      _savingDocument = false;
    });
  }

  Future<void> _requestCloseWindow() async {
    if (busy || _projectModalClosed != null) return;
    if (!await _confirmCloseDocument()) return;
    if (!mounted) return;
    await closeNativeWindow();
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
              onShowUpdate: () => unawaited(_promptUpdate(manual: true)),
              busy: busy,
              settingsOpen: _projectModalClosed != null,
              onSettings: ProjectImporter.supportsMpp
                  ? _showWriterSettings
                  : null,
              showWindowControls: hasCustomWindowControls,
              themeMode: widget.themeMode,
              onCycleTheme: widget.onCycleTheme,
              onPick: pickFile,
              onDrop: (bytes, name) => openBytes(bytes, name),
              onDropWithPath: (bytes, name, path) =>
                  openBytes(bytes, name, sourcePath: path),
              onDropPath: (path, name) => _openMppPath(path, name),
              recentDocuments: recentDocuments,
              onOpenRecent: _openRecent,
              onOpenDemo: () {
                if (!busy && _projectModalClosed == null) {
                  setState(() {
                    project = Project.demo();
                    _documentId = Object();
                  });
                }
              },
            )
          : WorkspaceScreen(
              key: ObjectKey(_documentId),
              project: project!,
              onHome: _home,
              onPick: pickFile,
              opening: busy,
              writeHint: _writeHint,
              onTaskChange: _editSession == null ? null : _saveTask,
              onResourceChange: _editSession == null ? null : _saveResource,
              onSaveDocument: _editSession == null ? null : _commitDocument,
              onCloseWindow: _requestCloseWindow,
              hasUnsavedChanges: _hasUnsavedChanges,
              onTaskDialogChanged: _onProjectModalChanged,
              showWindowControls: hasCustomWindowControls,
              themeMode: widget.themeMode,
              onCycleTheme: widget.onCycleTheme,
            ),
    ),
  );
}
