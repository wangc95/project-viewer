import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

enum UnsavedChangesChoice { save, discard, cancel }

class UnsavedChangesResult {
  const UnsavedChangesResult(this.choice, {this.error});

  final UnsavedChangesChoice choice;
  final String? error;
}

Future<UnsavedChangesResult?> showUnsavedChangesDialog({
  required BuildContext context,
  required String name,
  required Future<String?> Function() onSave,
}) => showDialog<UnsavedChangesResult>(
  context: context,
  barrierDismissible: false,
  builder: (context) => _UnsavedChangesDialog(name: name, onSave: onSave),
);

class _UnsavedChangesDialog extends StatefulWidget {
  const _UnsavedChangesDialog({required this.name, required this.onSave});

  final String name;
  final Future<String?> Function() onSave;

  @override
  State<_UnsavedChangesDialog> createState() => _UnsavedChangesDialogState();
}

class _UnsavedChangesDialogState extends State<_UnsavedChangesDialog> {
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    String? error;
    try {
      error = await widget.onSave();
    } catch (_) {
      error = '无法确认保存结果。请重新打开原文件检查；请勿直接重试。';
    }
    if (!mounted) return;
    Navigator.pop(
      context,
      UnsavedChangesResult(UnsavedChangesChoice.save, error: error),
    );
  }

  void _finish(UnsavedChangesChoice choice) {
    if (_saving) return;
    Navigator.pop(context, UnsavedChangesResult(choice));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('有未保存的更改'),
      content: Text('文档「${widget.name}」有尚未保存的修改。\n\n是否在关闭前保存这些变更？'),
      actions: [
        LensButton(
          '取消',
          onPressed: _saving
              ? null
              : () => _finish(UnsavedChangesChoice.cancel),
        ),
        LensButton(
          '不保存',
          onPressed: _saving
              ? null
              : () => _finish(UnsavedChangesChoice.discard),
        ),
        LensButton(
          _saving ? '保存中…' : '保存',
          loading: _saving,
          primary: true,
          onPressed: _saving ? null : _save,
        ),
      ],
    ),
  );
}
