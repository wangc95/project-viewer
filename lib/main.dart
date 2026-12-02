import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'models/project.dart';
import 'screens/welcome_screen.dart';
import 'screens/workspace_screen.dart';
import 'widgets/design_system.dart';

void main() => runApp(const ProjectLensApp());

class ProjectLensApp extends StatelessWidget {
  const ProjectLensApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'ProjectLens · Microsoft Project 文件查看器',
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

  Future<void> pickFile() async {
    if (busy) return;
    try {
      final result = await FilePicker.pickFile(
        dialogTitle: '打开 Microsoft Project 文件',
        type: FileType.custom,
        allowedExtensions: ['xml', 'mpp', 'mpt', 'mpx'],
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
      await openBytes(bytes, file.name);
    } catch (_) {
      if (mounted) {
        showInformation(context, '无法打开文件', '文件选择器未能读取此文件，请尝试将文件拖拽到欢迎页。');
      }
    }
  }

  Future<void> openBytes(Uint8List bytes, String name) async {
    if (busy) return;
    if (bytes.length > 200 * 1024 * 1024) {
      showInformation(context, '文件过大', '请选择小于 200 MB 的项目文件。');
      return;
    }
    if (!name.toLowerCase().endsWith('.xml')) {
      showInformation(
        context,
        '此格式暂不支持',
        '当前版本支持 Microsoft Project XML（MSPDI）文件。\n\n请在 Microsoft Project 中选择「文件 → 另存为 → XML 格式」，然后打开导出的 .xml 文件。\n\n也可以返回欢迎页，点击「查看示例项目」体验界面。',
      );
      return;
    }
    setState(() => busy = true);
    try {
      // Yield to the renderer so the loading state is visible before parsing.
      await Future<void>.delayed(Duration.zero);
      final parsed = Project.fromXml(utf8.decode(bytes), name);
      if (mounted) setState(() => project = parsed);
    } on FormatException catch (error) {
      if (mounted) {
        showInformation(
          context,
          '项目文件无效',
          '无法读取此项目。请确认它是 Microsoft Project 导出的 XML 文件。\n\n${error.message.length > 180 ? error.message.substring(0, 180) : error.message}',
        );
      }
    } catch (_) {
      if (mounted) {
        showInformation(context, '读取失败', '未能解析此项目文件，请确认文件完整并重新导出 XML。');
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
            onPick: pickFile,
            onDrop: openBytes,
            onOpenDemo: () => setState(() => project = Project.demo()),
          )
        : WorkspaceScreen(
            key: ObjectKey(project),
            project: project!,
            onHome: () => setState(() => project = null),
            onPick: pickFile,
          ),
  );
}
