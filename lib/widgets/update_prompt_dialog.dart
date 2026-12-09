import 'package:material_ui/material_ui.dart';

import '../services/app_updates.dart';
import 'design_system.dart';

/// Shows the new version, what changed, and the choice to update now or skip
/// this release. Downloading happens inside the dialog so its progress and
/// failures stay next to the release they belong to.
Future<void> showUpdatePrompt({
  required BuildContext context,
  required UpdateController controller,
  required UpdateRelease release,
}) => showDialog<void>(
  context: context,
  barrierLabel: '关闭更新提示',
  builder: (context) => Theme(
    // Release notes are arbitrary CJK text, so keep the full font stack even
    // when the welcome page itself renders without the project fonts.
    data: lensTheme(brightness: Theme.of(context).brightness),
    child: _UpdatePromptDialog(controller: controller, release: release),
  ),
);

String _versionLabel(String version) {
  final trimmed = version.trim();
  return trimmed.startsWith('v') ? trimmed : 'v$trimmed';
}

class _UpdatePromptDialog extends StatelessWidget {
  const _UpdatePromptDialog({required this.controller, required this.release});

  final UpdateController controller;
  final UpdateRelease release;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final colors = LensColors.of(context);
      final stage = controller.stage;
      final downloading = stage == UpdateStage.downloading;
      final installing = stage == UpdateStage.installing;
      final failed = stage == UpdateStage.error;
      final busy = downloading || installing;
      final progress = controller.progress;
      final percent = progress == null
          ? null
          : (progress.clamp(0.0, 1.0) * 100).round();
      final notes = release.notes.trim();
      return AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        actionsOverflowButtonSpacing: 6,
        title: Text(
          '发现新版本 ${_versionLabel(release.version)}',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Text(
                controller.version.isEmpty
                    ? '当前版本未知'
                    : '当前版本 ${_versionLabel(controller.version)}',
                style: TextStyle(fontSize: 12, color: colors.muted),
              ),
              Container(
                constraints: const BoxConstraints(maxHeight: 280),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    notes.isEmpty
                        ? '本次更新未提供详细说明，可在 GitHub Release 页面查看。'
                        : notes,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.8,
                      color: notes.isEmpty ? colors.muted : colors.text,
                      fontFamily: 'NotoSansSC',
                    ),
                  ),
                ),
              ),
              if (downloading)
                Row(
                  children: [
                    Expanded(
                      child: LinearProgressIndicator(
                        value: progress?.clamp(0.0, 1.0),
                        minHeight: 6,
                        backgroundColor: colors.track,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      percent == null ? '下载中…' : '下载中 $percent%',
                      style: TextStyle(fontSize: 11, color: colors.muted),
                    ),
                  ],
                ),
              if (installing)
                Text(
                  '下载完成，正在安装。应用即将自动重启。',
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              if (failed)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    controller.message ?? '更新失败，请稍后重试。',
                    style: TextStyle(fontSize: 12, color: colors.red),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (installing)
            LensButton('安装中…', primary: true, onPressed: null)
          else ...[
            LensButton(
              downloading
                  ? '后台下载'
                  : failed
                  ? '关闭'
                  : '忽略本次更新',
              quiet: true,
              onPressed: () {
                if (!downloading && !failed) controller.ignore();
                Navigator.pop(context);
              },
            ),
            LensButton(
              downloading
                  ? percent == null
                        ? '下载中…'
                        : '下载中 $percent%'
                  : failed
                  ? '重试下载'
                  : '下载更新',
              primary: true,
              onPressed: busy ? null : controller.install,
            ),
          ],
        ],
      );
    },
  );
}
