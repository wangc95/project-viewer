import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/design_system.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.onOpenDemo,
    required this.onPick,
    required this.onDrop,
    this.busy = false,
  });
  final VoidCallback onOpenDemo, onPick;
  final Future<void> Function(Uint8List, String) onDrop;
  final bool busy;
  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final recentKey = GlobalKey();
  String query = '';
  bool dragging = false;
  final searchController = TextEditingController();
  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      LayoutBuilder(
        builder: (context, constraints) => HorizontalBar(
          height: 64,
          padding: 32,
          children: [
            const Brand(subtitle: true),
            const SizedBox(width: 40),
            LensButton(
              '打开文件',
              quiet: true,
              color: LensColors.primary,
              onPressed: widget.busy ? null : widget.onPick,
            ),
            LensButton(
              '最近项目',
              quiet: true,
              onPressed: () => Scrollable.ensureVisible(
                recentKey.currentContext!,
                duration: const Duration(milliseconds: 350),
              ),
            ),
            LensButton('项目模板', quiet: true, onPressed: _templates),
            LensButton('帮助中心', quiet: true, onPressed: _help),
            SizedBox(
              width: constraints.maxWidth > 1150
                  ? constraints.maxWidth - 1020
                  : 24,
            ),
            SearchBox(
              hint: '搜索项目或文件',
              width: 268,
              controller: searchController,
              onChanged: (value) => setState(() => query = value),
            ),
            const SizedBox(width: 12),
            Tooltip(
              message: '关于 ProjectLens',
              child: LensButton(
                '',
                icon: Icons.settings_outlined,
                onPressed: () => showInformation(
                  context,
                  '关于 ProjectLens',
                  'ProjectLens v0.1.0\nMicrosoft Project 文件查看器\n\n支持本地 XML（MSPDI）导入、甘特图和任务表查看。文件始终保留在你的设备中。',
                ),
              ),
            ),
          ],
        ),
      ),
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
      Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 32),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: LensColors.border)),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              'v0.1.0',
              style: TextStyle(fontSize: 11, color: LensColors.muted),
            ),
          ],
        ),
      ),
    ],
  );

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
        onDragEntered: (_) => setState(() => dragging = true),
        onDragExited: (_) => setState(() => dragging = false),
        onDragDone: (details) async {
          setState(() => dragging = false);
          if (widget.busy || details.files.isEmpty) return;
          if (details.files.length > 1) {
            showInformation(context, '请选择单个文件', '每次打开一个项目文件。');
            return;
          }
          final file = details.files.first;
          if (await file.length() > 200 * 1024 * 1024) {
            if (mounted) {
              showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
            }
            return;
          }
          try {
            await widget.onDrop(await file.readAsBytes(), file.name);
          } catch (_) {
            if (mounted) showInformation(context, '无法读取文件', '请检查文件是否可访问后重试。');
          }
        },
        child: CustomPaint(
          foregroundPainter: DashedBorder(
            color: dragging ? LensColors.primary : const Color(0xFFC9CFE3),
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 42),
            decoration: BoxDecoration(
              color: dragging ? LensColors.lavender : Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: const BoxDecoration(
                    color: LensColors.lavender,
                    shape: BoxShape.circle,
                  ),
                  child: widget.busy
                      ? const Padding(
                          padding: EdgeInsets.all(18),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.upload_file_outlined,
                          color: LensColors.primary,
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
                const Text(
                  '单文件最大 200 MB · 文件仅在本地读取',
                  style: TextStyle(fontSize: 12, color: LensColors.muted),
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
                      onPressed: widget.busy ? null : widget.onPick,
                    ),
                    LensButton(
                      '查看示例项目',
                      icon: Icons.play_circle_outline_rounded,
                      quiet: true,
                      color: LensColors.primary,
                      height: 43,
                      onPressed: widget.onOpenDemo,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                const Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.center,
                  children: [
                    Text(
                      '支持格式',
                      style: TextStyle(fontSize: 11, color: LensColors.muted),
                    ),
                    LensBadge(
                      '.XML (MSPDI)',
                      color: LensColors.text,
                      background: Color(0xFFF1F3F9),
                    ),
                    Tooltip(
                      message: 'MPP / MPT / MPX 格式解析待接入，可先导出 XML 文件查看',
                      child: Text(
                        'MPP / MPT / MPX 即将支持',
                        style: TextStyle(fontSize: 10, color: LensColors.muted),
                      ),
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
        key: recentKey,
        children: [
          const Icon(Icons.history_rounded, size: 18, color: LensColors.text),
          const SizedBox(width: 8),
          const Text(
            '最近项目',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          const LensBadge(
            '4',
            color: LensColors.muted,
            background: Color(0xFFE9ECF4),
          ),
          const Spacer(),
          LensButton(
            '查看全部示例',
            quiet: true,
            icon: Icons.arrow_forward_rounded,
            onPressed: () {
              searchController.clear();
              setState(() => query = '');
            },
          ),
        ],
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, constraints) {
          final cards =
              [
                    (
                      '智能制造 MES 上线项目.mpp',
                      '2.4 MB · 示例项目',
                      22,
                      12,
                      20,
                      42,
                      LensColors.primary,
                    ),
                    (
                      '企业 ERP 系统升级计划.mpp',
                      '1.8 MB · 示例项目',
                      48,
                      8,
                      16,
                      68,
                      LensColors.teal,
                    ),
                    (
                      '研发中心建设项目.mpp',
                      '3.1 MB · 示例项目',
                      36,
                      15,
                      24,
                      25,
                      const Color(0xFF2563EB),
                    ),
                    (
                      '新品导入 NPI 项目.mpp',
                      '980 KB · 示例项目',
                      18,
                      6,
                      8,
                      15,
                      LensColors.amber,
                    ),
                  ]
                  .where(
                    (c) => c.$1.toLowerCase().contains(query.toLowerCase()),
                  )
                  .toList();
          if (cards.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(40),
              child: Center(
                child: Text(
                  '没有匹配的项目，试试其他关键词',
                  style: TextStyle(color: LensColors.muted),
                ),
              ),
            );
          }
          return Wrap(
            spacing: 20,
            runSpacing: 20,
            children: cards
                .map(
                  (c) => SizedBox(
                    width: constraints.maxWidth < 640
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 20) / 2,
                    child: _projectCard(
                      c.$1,
                      c.$2,
                      c.$3,
                      c.$4,
                      c.$5,
                      c.$6,
                      c.$7,
                    ),
                  ),
                )
                .toList(),
          );
        },
      ),
    ],
  );

  Widget _projectCard(
    String name,
    String detail,
    int tasks,
    int resources,
    int weeks,
    int progress,
    Color color,
  ) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: widget.onOpenDemo,
      child: Container(
        padding: const EdgeInsets.all(17),
        decoration: BoxDecoration(
          border: Border.all(color: LensColors.border),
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
                    color: color.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.description_outlined,
                    color: color,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        detail,
                        style: const TextStyle(
                          fontSize: 11,
                          color: LensColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: LensColors.muted,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _stat(Icons.checklist_rounded, '$tasks 任务'),
                _stat(Icons.people_outline, '$resources 资源'),
                _stat(Icons.calendar_today_outlined, '$weeks 周'),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text(
                  '整体进度',
                  style: TextStyle(fontSize: 11, color: LensColors.text),
                ),
                const Spacer(),
                Text(
                  '$progress%',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ProgressTrack(progress, color: color),
          ],
        ),
      ),
    ),
  );

  Widget _stat(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 13, color: LensColors.muted),
      const SizedBox(width: 4),
      Text(label, style: const TextStyle(fontSize: 11, color: LensColors.text)),
    ],
  );

  Widget _information() => Column(
    children: [
      LensCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 17,
                  color: LensColors.primary,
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
      const LensCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 17,
                  color: LensColors.teal,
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
              '所有解析均在本地完成，文件不会离开你的设备。默认以只读模式打开，避免误改源文件，宏与外部链接不会被执行。',
              style: TextStyle(
                fontSize: 12,
                height: 1.8,
                color: LensColors.text,
              ),
            ),
            SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                LensBadge(
                  '本地解析',
                  color: LensColors.teal,
                  background: Color(0xFFE6F7F5),
                ),
                LensBadge(
                  '零上传',
                  color: LensColors.teal,
                  background: Color(0xFFE6F7F5),
                ),
                LensBadge(
                  '只读保护',
                  color: LensColors.teal,
                  background: Color(0xFFE6F7F5),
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
            const Icon(
              Icons.check_circle_outline_rounded,
              size: 16,
              color: LensColors.green,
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
                    style: const TextStyle(
                      fontSize: 11,
                      color: LensColors.muted,
                    ),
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
    '1. 点击「查看示例项目」体验甘特图与任务表。\n2. 在 Microsoft Project 中将项目另存为 XML，再通过「浏览本地文件」导入。\n3. 点击阶段箭头折叠任务，点击任务行查看详情。\n4. 使用工具栏筛选任务、切换基线或调整时间轴缩放。\n5. 任务表支持搜索、排序、字段设置和 CSV 导出。\n\n当前版本尚未接入 MPP / MPT / MPX 二进制解析。',
  );
  void _templates() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text(
        '项目模板',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      content: const SizedBox(
        width: 360,
        child: Text(
          '从智能制造 MES 示例开始，查看 5 个阶段、22 条任务记录及 2 个里程碑。',
          style: TextStyle(height: 1.8),
        ),
      ),
      actions: [
        LensButton('取消', onPressed: () => Navigator.pop(context)),
        LensButton(
          '打开示例',
          primary: true,
          onPressed: () {
            Navigator.pop(context);
            widget.onOpenDemo();
          },
        ),
      ],
    ),
  );
}
