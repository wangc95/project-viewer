import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../services/local_file_picker.dart';
import '../services/mpp_writer_settings.dart';
import 'design_system.dart';

/// Edits a local draft and calls [onSave] only when the user saves it.
Future<void> showMppWriterSettingsDialog({
  required BuildContext context,
  required MppWriterConfiguration initial,
  required Future<void> Function(MppWriterConfiguration) onSave,
  Future<String?> Function(MppWriterFile) pickFile = _pickWriterFile,
  Future<String> Function(String, MppWriterFile) validateFile =
      validateMppWriterFile,
}) => showDialog<void>(
  context: context,
  barrierLabel: '关闭 MPP 写入设置',
  builder: (context) => Theme(
    data: lensTheme(brightness: Theme.of(context).brightness),
    child: _MppWriterSettingsDialog(
      initial: initial,
      onSave: onSave,
      pickFile: pickFile,
      validateFile: validateFile,
    ),
  ),
);

extension on MppWriterFile {
  String get suffix => this == MppWriterFile.jar ? 'jar' : 'lic';
  String get pickLabel => this == MppWriterFile.jar ? '选择 JAR 文件' : '选择许可证文件';
}

Future<String?> _pickWriterFile(MppWriterFile file) async {
  final picked = await pickLocalFile(
    dialogTitle: file.pickLabel,
    allowedExtensions: [file.suffix],
  );
  // Only a cancelled picker returns null. A result without a path still
  // needs to be rejected by validation.
  return picked == null ? null : picked.path ?? '';
}

class _MppWriterSettingsDialog extends StatefulWidget {
  const _MppWriterSettingsDialog({
    required this.initial,
    required this.onSave,
    required this.pickFile,
    required this.validateFile,
  });

  final MppWriterConfiguration initial;
  final Future<void> Function(MppWriterConfiguration) onSave;
  final Future<String?> Function(MppWriterFile) pickFile;
  final Future<String> Function(String, MppWriterFile) validateFile;

  @override
  State<_MppWriterSettingsDialog> createState() =>
      _MppWriterSettingsDialogState();
}

class _MppWriterSettingsDialogState extends State<_MppWriterSettingsDialog>
    implements PopEntry<void> {
  final _errorKey = GlobalKey();
  // Prevent dismissal as soon as save starts, even before the next build.
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(true);
  ModalRoute<dynamic>? _route;
  late MppWriterConfiguration _draft;
  String? _error;
  bool _dragging = false;
  bool _updating = false;

  bool get _saving => !canPopNotifier.value;
  bool get _busy => _saving || _updating;
  bool get _active => mounted && (_route?.isActive ?? true);
  bool get _current => _active && (_route?.isCurrent ?? true);
  bool get _canEdit => _current && !_busy;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route != route) {
      _route?.unregisterPopEntry(this);
      _route = route;
      _route?.registerPopEntry(this);
    }
  }

  @override
  void onPopInvoked(bool didPop) {}

  @override
  void onPopInvokedWithResult(bool didPop, void result) {}

  @override
  void dispose() {
    _route?.unregisterPopEntry(this);
    canPopNotifier.dispose();
    super.dispose();
  }

  void _cancel() {
    if (_current && !_saving) Navigator.of(context).pop();
  }

  void _clear() {
    if (!_canEdit) return;
    setState(() {
      _draft = const MppWriterConfiguration();
      _error = null;
    });
  }

  void _highlight(bool dragging) {
    if (_active && (!dragging || _canEdit) && _dragging != dragging) {
      setState(() => _dragging = dragging);
    }
  }

  void _showError(String message) {
    if (!_active) return;
    setState(() => _error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _errorKey.currentContext;
      if (_current && errorContext != null) {
        Scrollable.ensureVisible(errorContext);
      }
    });
  }

  // Stage validated paths separately so a failed second file cannot change
  // either field. The returned paths, not the picker aliases, are persisted.
  Future<MppWriterConfiguration?> _validatedDraft(
    Map<MppWriterFile, String> paths,
  ) async {
    var jar = _draft.jarPath;
    var license = _draft.licensePath;
    for (final entry in paths.entries) {
      final path = await widget.validateFile(entry.value, entry.key);
      if (!_active) return null;
      switch (entry.key) {
        case MppWriterFile.jar:
          jar = path;
        case MppWriterFile.license:
          license = path;
      }
    }
    return MppWriterConfiguration(jarPath: jar, licensePath: license);
  }

  Future<void> _updateDraft(
    Future<MppWriterConfiguration?> Function() prepare,
    String fallbackError,
  ) async {
    if (!_canEdit) return;
    setState(() {
      _updating = true;
      _dragging = false;
    });
    try {
      final next = await prepare();
      if (_active && next != null) {
        setState(() {
          _draft = next;
          _error = null;
        });
      }
    } on MppWriterSettingsException catch (error) {
      _showError(error.message);
    } catch (_) {
      _showError(fallbackError);
    } finally {
      if (_active) setState(() => _updating = false);
    }
  }

  Future<void> _selectFile(MppWriterFile file) => _updateDraft(() async {
    final path = await widget.pickFile(file);
    if (!_active || path == null) return null;
    return _validatedDraft({file: path});
  }, '无法打开文件选择器，请重试或从文件管理器拖入本地文件。');

  Future<void> _acceptDrop(List<DropItem> items) => _updateDraft(() async {
    if (items.isEmpty) {
      throw const MppWriterSettingsException('无法取得文件路径，请通过文件选择按钮重试。');
    }
    if (items.length > 2) {
      throw const MppWriterSettingsException('每次最多拖入一个 .jar 文件和一个 .lic 文件。');
    }
    final paths = <MppWriterFile, String>{};
    for (final item in items) {
      if (item.fromPromise) {
        throw const MppWriterSettingsException('请先将临时文件保存到本地，再拖入或选择。');
      }
      if (item is DropItemDirectory) {
        throw const MppWriterSettingsException('请拖入 .jar 或 .lic 文件，而不是文件夹。');
      }
      final file = switch (p.extension(item.path).toLowerCase()) {
        '.jar' => MppWriterFile.jar,
        '.lic' => MppWriterFile.license,
        _ => null,
      };
      if (file == null) {
        throw const MppWriterSettingsException('请仅拖入 .jar 或 .lic 文件。');
      }
      if (paths.containsKey(file)) {
        throw MppWriterSettingsException('请每次只拖入一个 .${file.suffix} 文件。');
      }
      paths[file] = item.path;
    }
    return _validatedDraft(paths);
  }, '无法访问拖入的文件，请通过文件选择按钮重试。');

  Future<void> _save() async {
    if (!_canEdit) return;
    if (!_draft.isEmpty &&
        (_draft.jarPath.isEmpty || _draft.licensePath.isEmpty)) {
      _showError('请选择 JAR 文件和许可证文件，或清除配置。');
      return;
    }
    final navigator = Navigator.of(context);
    final route = _route;
    setState(() {
      canPopNotifier.value = false;
      _error = null;
      _dragging = false;
    });
    try {
      // Check that the configured files (including any initial paths) still
      // exist and are accessible at the time they are saved.
      final configuration = _draft.isEmpty
          ? _draft
          : await _validatedDraft({
              MppWriterFile.jar: _draft.jarPath,
              MppWriterFile.license: _draft.licensePath,
            });
      if (!_active || configuration == null) return;
      await widget.onSave(configuration);
      if (_current) {
        navigator.pop();
      } else if (_active && route != null) {
        // Do not pop an unrelated route if one was pushed during persistence.
        navigator.removeRoute(route);
      }
    } on MppWriterSettingsException catch (error) {
      _showError(error.message);
    } catch (_) {
      _showError('无法保存配置，请重试。');
    } finally {
      if (_active) setState(() => canPopNotifier.value = true);
    }
  }

  Widget _fileField(MppWriterFile file, String path, LensPalette colors) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          LensButton(
            file.pickLabel,
            icon: Icons.folder_open_outlined,
            onPressed: _busy ? null : () => _selectFile(file),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.border),
            ),
            child: path.isEmpty
                ? Text('未选择', style: TextStyle(color: colors.muted))
                : SelectableText(path, style: TextStyle(color: colors.ink)),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    // The target wraps the dialog route, not just the dashed hint.
    return DropTarget(
      onDragEntered: (_) => _highlight(true),
      onDragExited: (_) => _highlight(false),
      onDragDone: (details) => _acceptDrop(details.files),
      child: ScrollNotificationObserver(
        child: AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(16),
          actionsOverflowButtonSpacing: 6,
          title: const Text(
            'MPP 写入设置',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text(
                  '仅选择从 Aspose 获取的 Aspose.Tasks for Java JAR 及其许可证。设置仅保存路径，许可证在打开 MPP 时验证。清除配置后需点击“保存”才会生效。',
                  style: TextStyle(color: colors.text),
                ),
                CustomPaint(
                  foregroundPainter: DashedBorder(
                    color: _dragging ? colors.primary : colors.border,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: _dragging ? colors.lavender : colors.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _updating ? '正在处理文件…' : '将 .jar 和 .lic 文件拖到窗口中（可分别拖入）',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.text),
                      ),
                    ),
                  ),
                ),
                _fileField(MppWriterFile.jar, _draft.jarPath, colors),
                _fileField(MppWriterFile.license, _draft.licensePath, colors),
                if (_error case final error?)
                  Semantics(
                    key: _errorKey,
                    liveRegion: true,
                    child: Text(error, style: TextStyle(color: colors.red)),
                  ),
              ],
            ),
          ),
          actions: [
            LensButton(
              '清除配置',
              quiet: true,
              onPressed: _busy || _draft.isEmpty ? null : _clear,
            ),
            LensButton('取消', onPressed: _saving ? null : _cancel),
            LensButton(
              _saving ? '保存中…' : '保存',
              primary: true,
              onPressed: _busy ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}
