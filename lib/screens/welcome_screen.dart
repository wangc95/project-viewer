import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/design_system.dart';
import '../services/app_updates.dart';
import '../services/project_importer.dart';
import '../services/recent_documents.dart';
import '../widgets/theme_toggle_button.dart';
import '../widgets/window_controls.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.onOpenDemo,
    required this.onPick,
    required this.onDrop,
    this.onDropWithPath,
    this.onDropPath,
    this.recentDocuments = const [],
    this.onOpenRecent,
    this.onSettings,
    this.settingsOpen = false,
    this.busy = false,
    this.showWindowControls = false,
    this.themeMode = ThemeMode.system,
    this.onCycleTheme,
    this.version,
    this.updateController,
    this.onCheckForUpdates,
    this.onShowUpdate,
  });
  final VoidCallback onOpenDemo, onPick;
  final Future<void> Function(Uint8List, String) onDrop;
  final Future<void> Function(Uint8List, String, String?)? onDropWithPath;
  final Future<void> Function(String, String)? onDropPath;
  final List<RecentDocument> recentDocuments;
  final Future<void> Function(RecentDocument)? onOpenRecent;
  final bool busy, settingsOpen;
  final bool showWindowControls;
  final ThemeMode themeMode;
  final VoidCallback? onCycleTheme, onSettings;
  final String? version;
  final UpdateController? updateController;
  final VoidCallback? onCheckForUpdates, onShowUpdate;
  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  LensPalette get colors => LensColors.of(context);

  String query = '';
  bool dragging = false;
  final searchController = TextEditingController();

  bool get _projectDropEnabled => !widget.busy && !widget.settingsOpen;
  bool get _canDropProject =>
      mounted &&
      _projectDropEnabled &&
      ModalRoute.of(context)?.isCurrent != false;

  @override
  void didUpdateWidget(covariant WelcomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_projectDropEnabled) dragging = false;
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  String get _versionLabel {
    final version = (widget.updateController?.version ?? widget.version ?? '')
        .trim();
    if (version.isEmpty) {
      final stage = widget.updateController?.stage;
      return stage == UpdateStage.error || stage == UpdateStage.unsupported
          ? '版本未知'
          : '版本读取中…';
    }
    return version.startsWith('v') ? version : 'v$version';
  }

  @override
  Widget build(BuildContext context) {
    final updates = widget.updateController;
    return updates == null
        ? _page()
        : AnimatedBuilder(animation: updates, builder: (_, _) => _page());
  }

  Widget _page() => Column(
    children: [
      _topBar(),
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(32, 28, 32, 40),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final main = _mainContent(constraints.maxWidth);
              final info = _information();
              return constraints.maxWidth >= 1050
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: main),
                        const SizedBox(width: 24),
                        SizedBox(width: 360, child: info),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [main, const SizedBox(height: 24), info],
                    );
            },
          ),
        ),
      ),
      _footer(),
    ],
  );

  Widget _footer() {
    final updates = widget.updateController;
    final stage = updates?.stage ?? UpdateStage.idle;
    final release = updates?.release;
    final progress = updates?.progress;
    final label = switch (stage) {
      UpdateStage.checking => '检查中…',
      UpdateStage.available => '查看更新',
      UpdateStage.downloading =>
        progress == null
            ? '下载中…'
            : '下载中 ${(progress.clamp(0, 1) * 100).round()}%',
      UpdateStage.installing => '安装中…',
      UpdateStage.error => '重试',
      UpdateStage.unsupported => '暂不支持更新',
      UpdateStage.idle => '检查更新',
    };
    // An available release always opens the prompt so its notes stay visible;
    // installation happens from the dialog, not from this footer button.
    final showRelease =
        release != null &&
        (stage == UpdateStage.available || stage == UpdateStage.error);
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      alignment: Alignment.centerRight,
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Text(
            _versionLabel,
            key: const ValueKey('app-version'),
            style: TextStyle(fontSize: 11, color: colors.muted),
          ),
          if (release != null && showRelease)
            Text(
              '新版本 v${release.version.replaceFirst(RegExp(r"^[vV]"), "")}',
              style: TextStyle(fontSize: 11, color: colors.primary),
            ),
          if (stage == UpdateStage.error ||
              (updates?.message?.isNotEmpty ?? false))
            Tooltip(
              message: updates?.message ?? '更新失败，请重试。',
              child: Text(
                stage == UpdateStage.error ? '更新失败' : '更新提示',
                style: TextStyle(fontSize: 11, color: colors.muted),
              ),
            ),
          if (updates?.busy ?? false)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: stage == UpdateStage.downloading
                    ? progress?.clamp(0, 1)
                    : null,
              ),
            ),
          if (updates != null)
            LensButton(
              label,
              key: const ValueKey('app-update-action'),
              quiet: true,
              color: colors.primary,
              height: 28,
              onPressed:
                  updates.busy ||
                      !updates.supported ||
                      (updates.version.isEmpty && stage == UpdateStage.idle)
                  ? null
                  : showRelease
                  ? widget.onShowUpdate
                  : widget.onCheckForUpdates,
            ),
        ],
      ),
    );
  }

  Widget _topBar() => LayoutBuilder(
    builder: (context, constraints) {
      final settings = widget.onSettings == null
          ? null
          : LensButton(
              '设置',
              icon: Icons.settings_outlined,
              quiet: true,
              onPressed: _projectDropEnabled ? widget.onSettings : null,
            );
      final wide = constraints.maxWidth >= (settings == null ? 800 : 960);
      final left = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Brand(subtitle: true),
          if (!wide && settings != null) ...[
            const SizedBox(width: 12),
            settings,
          ],
          const SizedBox(width: 32),
          LensButton('帮助中心', quiet: true, onPressed: _help),
        ],
      );
      final right = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (wide && settings != null) ...[settings, const SizedBox(width: 8)],
          SearchBox(
            hint: '搜索项目或文件',
            width: constraints.maxWidth < 900 ? 180 : 268,
            controller: searchController,
            onChanged: (value) => setState(() => query = value),
          ),
          const SizedBox(width: 12),
          ThemeToggleButton(
            mode: widget.themeMode,
            onPressed: widget.onCycleTheme,
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: '关于 ProjectViewer',
            child: LensButton(
              '',
              icon: Icons.info_outline_rounded,
              onPressed: () => showInformation(
                context,
                '关于 ProjectViewer',
                'ProjectViewer $_versionLabel\nMicrosoft Project 文件查看器\n\n桌面版支持本地 MPP / MPT / XML 导入、甘特图和任务表查看。文件始终保留在你的设备中。',
              ),
            ),
          ),
          if (widget.showWindowControls) ...[
            const SizedBox(width: 12),
            const WindowControls(),
          ],
        ],
      );
      return WindowDragRegion(
        enabled: widget.showWindowControls,
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 32),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(bottom: BorderSide(color: colors.border)),
          ),
          child: wide
              ? Row(
                  children: [
                    Expanded(child: left),
                    right,
                  ],
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [left, const SizedBox(width: 20), right],
                  ),
                ),
        ),
      );
    },
  );

  Future<void> _dropProject(DropDoneDetails details) async {
    if (!_canDropProject) return;
    setState(() => dragging = false);
    if (details.files.isEmpty) return;
    if (details.files.length > 1) {
      showInformation(context, '请选择单个文件', '每次打开一个项目文件。');
      return;
    }
    final file = details.files.first;
    try {
      final size = await file.length();
      if (!mounted || !_canDropProject) return;
      if (size > 200 * 1024 * 1024) {
        showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
        return;
      }
      final onDropPath = widget.onDropPath;
      final ext = file.name.split('.').last.toLowerCase();
      if (onDropPath != null &&
          ProjectImporter.supportsMpp &&
          file.path.isNotEmpty &&
          (ext == 'mpp' || ext == 'mpt')) {
        await onDropPath(file.path, file.name);
        return;
      }
      final bytes = await file.readAsBytes();
      if (!_canDropProject) return;
      final onDropWithPath = widget.onDropWithPath;
      if (onDropWithPath != null) {
        await onDropWithPath(bytes, file.name, file.path);
      } else {
        await widget.onDrop(bytes, file.name);
      }
    } catch (_) {
      if (mounted && _canDropProject) {
        showInformation(context, '无法读取文件', '请检查文件是否可访问后重试。');
      }
    }
  }

  Widget _mainContent(double width) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Text(
          '打开 .mpp，即刻读懂项目全貌',
          style: TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w700,
            height: 1.35,
            letterSpacing: -.7,
          ),
        ),
      ),
      const SizedBox(height: 24),
      DropTarget(
        enable: _projectDropEnabled,
        onDragEntered: (_) {
          if (_canDropProject) setState(() => dragging = true);
        },
        onDragExited: (_) {
          if (_projectDropEnabled && dragging) setState(() => dragging = false);
        },
        onDragDone: _dropProject,
        child: CustomPaint(
          foregroundPainter: DashedBorder(
            color: dragging ? colors.primary : colors.border,
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 42),
            decoration: BoxDecoration(
              color: dragging ? colors.lavender : colors.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: colors.lavender,
                    shape: BoxShape.circle,
                  ),
                  child: widget.busy
                      ? const Padding(
                          padding: EdgeInsets.all(18),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.upload_file_outlined,
                          color: colors.primary,
                          size: 29,
                        ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.busy ? '正在读取项目文件…' : '拖拽文件到此处，或点击选择本地文件',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '单文件最大 200 MB · 文件仅在本地读取',
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    LensButton(
                      '浏览本地文件',
                      icon: Icons.folder_open_outlined,
                      primary: true,
                      height: 43,
                      onPressed: _projectDropEnabled ? widget.onPick : null,
                    ),
                    LensButton(
                      '查看示例项目',
                      icon: Icons.play_circle_outline_rounded,
                      quiet: true,
                      color: colors.primary,
                      height: 43,
                      onPressed: widget.onOpenDemo,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.center,
                  children: [
                    Text(
                      '支持格式',
                      style: TextStyle(fontSize: 11, color: colors.muted),
                    ),
                    LensBadge(
                      '.XML (MSPDI)',
                      color: colors.text,
                      background: colors.surfaceVariant,
                    ),
                    LensBadge(
                      ProjectImporter.supportsMpp ? '.MPP / .MPT' : 'MPP 请用桌面版',
                      color: colors.text,
                      background: colors.surfaceVariant,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 28),
      Row(
        children: [
          Icon(Icons.history_rounded, size: 18, color: colors.text),
          const SizedBox(width: 8),
          const Text(
            '最近使用',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          LensBadge(
            '${widget.recentDocuments.length}',
            color: colors.muted,
            background: colors.surfaceVariant,
          ),
        ],
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, constraints) {
          final documents = widget.recentDocuments
              .where(
                (document) =>
                    document.name.toLowerCase().contains(query.toLowerCase()),
              )
              .toList();
          if (documents.isEmpty) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
              child: Center(
                child: Text(
                  widget.recentDocuments.isEmpty
                      ? '打开一个本地项目文件后，会在这里显示最近使用的文档。'
                      : '没有匹配的文档，试试其他关键词。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.muted),
                ),
              ),
            );
          }
          return Wrap(
            spacing: 20,
            runSpacing: 20,
            children: documents
                .map(
                  (document) => SizedBox(
                    width: constraints.maxWidth < 640
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 20) / 2,
                    child: _projectCard(document),
                  ),
                )
                .toList(),
          );
        },
      ),
    ],
  );

  Widget _projectCard(RecentDocument document) => Material(
    color: colors.surface,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: widget.onOpenRecent == null
          ? null
          : () => widget.onOpenRecent!(document),
      child: Container(
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.description_outlined,
                    color: colors.primary,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        document.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${_formatSize(document.sizeBytes)} · ${_formatOpenedAt(document.openedAt)}',
                        style: TextStyle(fontSize: 11, color: colors.muted),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.muted,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _stat(Icons.checklist_rounded, '${document.taskCount} 任务'),
                _stat(
                  Icons.calendar_today_outlined,
                  document.start == null || document.finish == null
                      ? '暂无任务日期'
                      : '${_formatDate(document.start!)} – ${_formatDate(document.finish!)}',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '整体进度',
                  style: TextStyle(fontSize: 11, color: colors.text),
                ),
                const Spacer(),
                Text(
                  '${document.progress}%',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colors.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ProgressTrack(document.progress, color: colors.primary),
          ],
        ),
      ),
    ),
  );

  String _formatSize(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatOpenedAt(DateTime date) {
    final local = date.toLocal();
    final now = DateTime.now();
    if (local.year == now.year &&
        local.month == now.month &&
        local.day == now.day) {
      return '今天 ${_twoDigits(local.hour)}:${_twoDigits(local.minute)} 打开';
    }
    return '${_formatDate(local)} 打开';
  }

  String _formatDate(DateTime date) =>
      '${date.year}-${_twoDigits(date.month)}-${_twoDigits(date.day)}';

  String _twoDigits(int value) => value.toString().padLeft(2, '0');

  Widget _stat(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 13, color: colors.muted),
      const SizedBox(width: 4),
      Text(label, style: TextStyle(fontSize: 11, color: colors.text)),
    ],
  );

  Widget _information() => Column(
    children: [
      LensCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 17,
                  color: colors.primary,
                ),
                SizedBox(width: 8),
                Text(
                  '项目查看，一目了然',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _feature('甘特图与任务层级', '任务、汇总任务、里程碑与依赖关系'),
            _feature('关键路径高亮', '快速定位影响项目进度的关键任务'),
            _feature('进度与基线对比', '直观查看完成比例与示例计划基线'),
            _feature('任务表与资源信息', '工期、前置任务与资源分配集中展示'),
            _feature('搜索、筛选与导出', '按状态查找任务，导出 CSV 表格', last: true),
          ],
        ),
      ),
      const SizedBox(height: 20),
      LensCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 17,
                  color: colors.teal,
                ),
                SizedBox(width: 8),
                Text(
                  '安全与隐私',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            SizedBox(height: 12),
            Text(
              '所有解析均在本地完成，文件不会离开你的设备。默认只读；配置 MPP 写入组件后，只有确认保存才会修改原文件。',
              style: TextStyle(fontSize: 12, height: 1.8, color: colors.text),
            ),
            SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                LensBadge(
                  '本地解析',
                  color: colors.teal,
                  background: colors.isDark
                      ? colors.teal.withValues(alpha: .16)
                      : const Color(0xFFE6F7F5),
                ),
                LensBadge(
                  '零上传',
                  color: colors.teal,
                  background: colors.isDark
                      ? colors.teal.withValues(alpha: .16)
                      : const Color(0xFFE6F7F5),
                ),
                LensBadge(
                  '原文件保护',
                  color: colors.teal,
                  background: colors.isDark
                      ? colors.teal.withValues(alpha: .16)
                      : const Color(0xFFE6F7F5),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  Widget _feature(String title, String description, {bool last = false}) =>
      Padding(
        padding: EdgeInsets.only(bottom: last ? 0 : 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.check_circle_outline_rounded,
              size: 16,
              color: colors.green,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(fontSize: 11, color: colors.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  void _help() => showInformation(
    context,
    '帮助中心',
    '1. 点击「查看示例项目」体验甘特图与任务表。\n2. 桌面版可通过「浏览本地文件」直接打开 MPP / MPT，或导入 XML。\n3. 点击阶段箭头折叠任务，点击任务行查看详情。\n4. 使用工具栏筛选任务、切换基线或调整时间轴缩放。\n5. 任务表支持搜索、排序、字段设置和 CSV 导出。\n\nMPP 解析在桌面版本地完成，浏览器版可导入 XML。受密码保护的 MPP 暂不支持。',
  );
}
