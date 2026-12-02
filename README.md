# ProjectLens · mpp-viewer

基于 Flutter 的 Microsoft Project 文件查看器。按 Calicat 设计实现欢迎页、甘特图和任务表，适用于桌面窗口，同时支持窄屏横向滚动。

设计文件：https://www.calicat.cn/design/2128052654787891200?node-id=1-0

## 运行

使用 **Flutter 3.50.1 / Dart 3.14 或更新版本**。项目使用 Flutter 新版独立的 `material_ui` 组件库，已生成 Web 与 Linux 工程。

```bash
flutter pub get
flutter run -d chrome
```

Linux 桌面版已在 Ubuntu 26.04 x86_64 上完成 Release 构建和原生首帧渲染验证。开发构建需要 Clang、pkg-config 和 GTK 3 开发库，可运行：

```bash
flutter run -d linux
```

本次开发环境的 Flutter SDK 位于 `/home/wangc/.cache/projectlens-flutter`。如果 `flutter` 尚未加入 PATH，可以使用：

```bash
/home/wangc/.cache/projectlens-flutter/bin/flutter run -d chrome
```

进入应用后点击「查看示例项目」，即可体验甘特图、任务表和任务详情。示例日期沿用设计稿中的 2026 年 3 月至 7 月，不代表当前项目状态。

## Linux 桌面软件

已经生成当前 Ubuntu 26.04 x86_64 系统的原生桌面包，运行不需要 Flutter SDK：

- `dist/ProjectLens-0.1.0-linux-x64/projectlens`：直接运行的便携版入口。
- `dist/ProjectLens-0.1.0-linux-x64.tar.gz`：完整便携压缩包。
- `dist/projectlens_0.1.0_amd64.deb`：Ubuntu 安装包，安装后可在应用菜单打开 ProjectLens。
- `dist/SHA256SUMS`：安装包及压缩包的校验值。

直接运行：

```bash
./dist/ProjectLens-0.1.0-linux-x64/projectlens
```

如需安装到系统，由用户执行（需要管理员权限；本次仅构建，未安装）：

```bash
sudo apt install ./dist/projectlens_0.1.0_amd64.deb
```

一键重新构建和打包：

```bash
./scripts/build-linux.sh
```

当前环境所需开发依赖已解压至用户缓存 `/home/wangc/.cache/projectlens-linux-toolchain`，脚本会自动使用，不修改系统软件包。其他机器可自行安装 `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev`。包内只包含运行所需 Flutter 引擎、AOT 代码及资源，不包含开发工具链。

桌面包验证方式及兼容说明见 `docs/linux-desktop.md`。

## 已实现

- **欢迎页**：品牌导航、文件选择与拖拽区域、示例项目卡片、项目搜索、能力说明和隐私卡片。
- **甘特图**：月 / 周刻度、任务层级、阶段折叠、完成进度、关键任务高亮、里程碑、前置依赖连线、缩放、示例基线。
- **任务表**：阶段分组、名称 / 资源 / ID 搜索、任务状态筛选、按开始日期排序、紧凑密度、字段显示设置、资源头像和完成百分比。
- **共享交互**：切换视图保留筛选和折叠状态，点击任务打开只读详情抽屉，导出当前筛选结果为 UTF-8 BOM CSV（可在 Excel 打开）。
- **本地文件读取**：导入 Microsoft Project 导出的 XML（MSPDI），读取任务层级、日期、进度、资源分配、关键任务标志、前置任务和备注；文件不上传。
- **适配**：桌面双栏布局、窄屏信息栏堆叠、工具栏与大表格横向滚动。本地打包中文字体，避免运行时下载字体。

## 文件格式与范围

本次交付以三个页面和界面交互为主。**尚未接入 MPP / MPT / MPX 格式解析器**，选择这些文件会提示转换为 XML，不会用示例数据冒充读取结果。

可以在 Microsoft Project 中将项目另存为 XML，再通过应用导入。仓库中的 `assets/examples/sample-project.xml` 可用于验证本地文件读取。

基线开关只展示内置示例的演示基线；当前 XML 导入不读取真实基线。依赖线当前展示完成到开始的关系；完整的依赖类型、工作日历、时差和排程计算不在本次范围内。资源、日历、时间线和报表页签保留设计位置，当前不可切换。欢迎页的项目卡片是设计示例入口，不是持久化的本机历史记录。

## 验证与构建

```bash
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn
```

测试覆盖 XML 数据解析、无效文件处理、CSV 字符转义、欢迎页进入示例、视图切换、搜索、任务详情、阶段折叠、关键任务筛选及窄屏无溢出。

Web 构建产物位于 `build/web`，可使用静态服务器预览：

```bash
python3 -m http.server 4387 --directory build/web
```

## 代码结构

```text
lib/
  main.dart                       应用入口、文件读取与页面状态
  models/project.dart             项目 / 任务模型、MSPDI 导入和 CSV 导出
  screens/welcome_screen.dart      欢迎页
  screens/workspace_screen.dart    应用栏、页签、工具栏、筛选和详情抽屉
  screens/gantt_view.dart          甘特图、刻度、任务条和依赖连线
  screens/task_table_view.dart     任务表
  widgets/design_system.dart      颜色、字体、按钮、徽标和卡片
  widgets/task_name.dart           任务层级与图标
assets/
  examples/sample-project.xml      可导入的 MSPDI 示例
  fonts/                          Noto Sans CJK SC 字体与许可证
```

项目采用仓库中的 Apache-2.0 许可证，字体许可证见 `assets/fonts/LICENSE.txt`。
