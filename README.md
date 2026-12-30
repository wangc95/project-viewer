# ProjectViewer · project-viewer

基于 Flutter 的 Microsoft Project 文件查看器。按 Calicat 设计实现欢迎页、甘特图和任务表，适用于桌面窗口，同时支持窄屏横向滚动。

设计文件：https://www.calicat.cn/design/2128052654787891200?node-id=1-0

## 运行

使用 **Flutter 3.50.1 / Dart 3.14 或更新版本**。项目使用 Flutter 新版独立的 `material_ui` 组件库，已生成 Web、Linux 与 Windows 桌面工程。

```bash
flutter pub get
flutter run -d chrome
```

Linux 桌面版已在 Ubuntu 26.04 x86_64 上完成 Release 构建和原生首帧渲染验证。开发构建需要 Clang、pkg-config 和 GTK 3 开发库，可运行：

```bash
./scripts/build-mpp-parser.sh
flutter run -d linux
```

确保 Flutter SDK 的 `bin` 目录已加入 `PATH`，然后可直接运行 `flutter` 命令。

进入应用后点击「查看示例项目」，即可体验甘特图、任务表和任务详情。示例日期沿用设计稿中的 2026 年 3 月至 7 月，不代表当前项目状态。

## Tag 发布与安装包

推送版本 tag（例如 `v0.0.3`）会自动校验它与 `pubspec.yaml` 版本一致，并在 GitHub Actions 的 x64 / arm64 runner 上构建 Linux、Windows 和 macOS 桌面包。三个平台全部构建成功后，工作流会创建或更新对应的 GitHub Release 并上传安装包及 SHA-256 校验文件。

- Linux：`.deb` 安装包与便携版 `.tar.gz`。
- Windows：Inno Setup 安装程序 `.exe` 与便携版 `.zip`；均包含本地 MPP 解析器和对应平台的 Java 运行时。
- macOS：Intel x64 与 Apple Silicon 两个 `.dmg` 磁盘映像，以及对应的 `.zip`；均包含本地 MPP 解析器和对应架构的 Java 运行时。

手动构建 Windows 安装包需要 Windows x64、Flutter 3.50.1、JDK 21、Maven、Python 3 和 Inno Setup 6：先运行 `scripts/build-mpp-parser.ps1`，再执行 `flutter build windows --release` 与 `scripts/package-windows.ps1`。

手动构建 macOS 安装包需要在 macOS 12 或更新版本上安装 Xcode 命令行工具、Flutter 3.50.1、JDK 21（含 jlink）和 Maven。内置的 Java 运行时只包含单一 CPU 架构，因此 Intel 与 Apple Silicon 包必须在对应架构的机器上分别构建：

```bash
./scripts/build-mpp-parser.sh
FLUTTER_XCODE_ARCHS=arm64 flutter build macos --release   # 或 x86_64
./scripts/package-macos.sh
```

`scripts/package-macos.sh` 会校验应用与内置 Java 运行时架构一致、重新做临时签名（Apple Silicon 上未签名的程序无法启动）、跑一次解析器冒烟测试，再输出包含「应用程序」快捷方式的 `.dmg`、`.zip` 与 `SHA256SUMS-macos-<arch>.txt`。若已配置 Apple Developer ID，可设置 `MACOS_SIGN_IDENTITY` 进行正式签名；当前流程不做公证，用户首次打开需点击拦截提示中的「完成」，再到「系统设置 → 隐私与安全性 → 仍要打开」放行（macOS 12 为「系统偏好设置 → 安全性与隐私 → 通用 → 仍要打开」）；若提示「已损坏」，可执行 `xattr -dr com.apple.quarantine /Applications/ProjectViewer.app` 后重试。

桌面版启动后会在后台检查本仓库的最新正式 Release，也可点击欢迎页底部版本号旁的「检查更新」。发现更高版本时会弹出更新提示，显示当前版本、新版本号与该 Release 的更新说明，并提供「忽略本次更新」和「下载更新」两个选择：忽略后本次会话与之后的启动都不再自动提示该版本，直到出现更高的版本；下载后取回当前平台与安装方式对应的包，验证 Release 中的 SHA-256 校验值，再安装并重启。弹窗内会显示下载进度，关闭弹窗后下载仍在后台继续，欢迎页底部的按钮也会同步显示进度。系统安装版需要确认管理员授权，便携版需要对应用目录及其父目录有写权限。更新失败可在弹窗内重试，便携版目录替换失败会恢复备份。浏览器版不提供自动安装。

macOS 的更新流程与其他桌面版一致，但细节不同：下载对应的 `ProjectViewer-<版本>-macos-<架构>.dmg`，挂载后校验包内应用的代码签名与 Bundle 标识，确认内置解析器运行时架构正确，再暂存并复刻到应用位置。应用位于用户可写目录（如下载或自定义目录）时直接原地替换；位于 `/Applications` 时通过一次系统授权对话框完成备份、替换与失败回滚。更新过程会先退出当前进程，由独立脚本在退出后替换应用并重新启动。

macOS 上也可以在 Finder 中双击 `.mpp` / `.mpt` 文件直接打开：首次使用时如系统询问用什么程序打开，请选择 ProjectViewer。应用已在运行时会把文件转发到现有窗口，未运行时会随启动一并打开。

发布更新时需提高 `pubspec.yaml` 的语义版本（仅修改 `+build` 不触发更新），保留上述包名、Windows AppId 和校验文件。首次使用更新功能需手动安装包含该功能的版本；更早的版本无法自行获得更新按钮。

## Linux 桌面软件

发布 tag 后，GitHub Actions 会在 Ubuntu 24.04 x86_64 上构建 Linux 原生桌面包；安装运行不需要 Flutter SDK 或单独安装 Java：

- `dist/ProjectViewer-0.0.3-linux-x64/projectviewer`：直接运行的便携版入口。
- `dist/ProjectViewer-0.0.3-linux-x64.tar.gz`：完整便携压缩包。
- `dist/projectviewer_0.0.3_amd64.deb`：Ubuntu 安装包，安装后可在应用菜单打开 ProjectViewer。
- `dist/SHA256SUMS`：安装包及压缩包的校验值。

直接运行：

```bash
./dist/ProjectViewer-0.0.3-linux-x64/projectviewer
```

如需安装到系统，由用户执行（需要管理员权限；本次仅构建，未安装）：

```bash
sudo apt install ./dist/projectviewer_0.0.3_amd64.deb
```

一键重新构建和打包：

```bash
./scripts/build-linux.sh
```

Linux 桌面构建需要 Clang、CMake、Ninja、pkg-config、GTK 3 和 LZMA 开发库；也可通过 `PROJECTVIEWER_TOOLCHAIN` 指定已准备好的本地工具链。MPP 解析器构建需要 Maven 和 JDK 21。包内包含 Flutter 引擎、AOT 代码、本地 MPXJ 解析器及精简 Java 运行时，不包含开发编译器。

桌面包验证方式及兼容说明见 `docs/linux-desktop.md`。

## 已实现

- **欢迎页**：品牌导航、文件选择与拖拽区域、示例项目卡片、项目搜索、能力说明和隐私卡片。
- **甘特图**：月 / 周刻度、任务层级、阶段折叠、完成进度、关键任务高亮、里程碑、前置依赖连线、缩放、示例基线。
- **任务表**：阶段分组、名称 / 资源 / ID 搜索、任务状态筛选、按开始日期排序、紧凑密度、字段显示设置、资源头像和完成百分比。
- **共享交互**：切换视图保留筛选和折叠状态，点击任务打开详情抽屉，导出当前筛选结果为 UTF-8 BOM CSV（可在 Excel 打开）。桌面版隐藏系统标题栏，并将最小化、最大化 / 还原、关闭按钮集成到现有页面顶栏，避免重复标题栏；顶栏仍可拖动窗口。
- **MPP 任务编辑（可选）**：配置本地授权写入组件后，可在甘特图和任务表中新增普通或汇总任务、调整普通任务归属、分配资源、编辑前置关系，或删除符合条件的任务。编辑先写入文档旁的临时草稿，顶栏出现「保存」按钮；点击或按 `Ctrl+S` 才会替换原 `.mpp`，关闭未保存文档时会提示确认。保存不会自动创建备份，默认安装不含商业组件和许可证。
- **本地文件读取**：桌面版直接读取 MPP / MPT，并支持 XML（MSPDI）。读取任务层级、日期、实际工作日工期、进度、资源分配、关键任务标志、前置关系、基线和备注；文件不上传。
- **适配**：桌面双栏布局、窄屏信息栏堆叠、工具栏与大表格横向滚动。本地打包中文字体，避免运行时下载字体。

## 文件格式与范围

桌面版使用独立进程中的 **MPXJ 16.11.0** 读取 `.mpp` / `.mpt`，不需要 Microsoft Project 或云端 API。欢迎页可选择文件或拖拽文件；导入后甘特图、任务表和详情使用真实项目数据。浏览器版仍支持 XML，选择 MPP 时提示使用桌面版。

MPP 的实际工期使用 MPXJ 从文件读取的工作日工期，不再以日期跨度估算；读取保存的默认基线，支持 FS / SS / FF / SF 依赖端点。依赖延迟保存于数据模型中，当前表格主要显示前置 ID 和非 FS 类型，不重新计算排程。当前尚不支持 MPX、密码输入、自定义字段全量展示、基线 1–10、工作日历编辑和重新排程。没有有效日期的任务会跳过并通知；有效但没有可显示任务的 MPP 会打开为空工作区。

解析进程默认上限 512 MB、90 秒，输入最大 200 MB，输出最大 64 MB。读取时不修改源文件，MPXJ 尊重密码保护，不自动加载外部子项目。

### 保存任务到原 MPP

在 Linux、macOS 或 Windows 欢迎页点击「设置」，选择或拖入 [Aspose.Tasks for Java](https://docs.aspose.com/tasks/java/licensing/) 的 `.jar` 和有效的 `.lic`，保存后打开 MPP 即可；未配置时仍为只读。编辑内容先缓存到文档所在文件夹的临时草稿；存在变更时顶栏显示「保存」按钮，点击或按 `Ctrl+S`（macOS 为 `Cmd+S`）后才写入原文件，关闭未保存文档时会提示是否保存。支持范围和保存说明见 [MPP 解析与写回](docs/mpp-parser.md#原文件写回可选)。保存不会改成 CSV、XML 或项目副本，也不会上传文件。

资源、日历、时间线和报表页签仍保留为禁用入口。欢迎页示例卡片不是持久化历史。

## 验证与构建

```bash
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn
```

新增 Java 解析器测试及使用真实二进制文件的 Dart 集成测试，覆盖旧版 / 新版 MPP、资源、层级、前置关系、基线、密码保护和导入后的页面显示。原有测试覆盖 XML 数据解析、无效文件处理、CSV 字符转义、欢迎页进入示例、视图切换、搜索、任务详情、阶段折叠、关键任务筛选及窄屏无溢出。

Web 构建产物位于 `build/web`，可使用静态服务器预览：

```bash
python3 -m http.server 4387 --directory build/web
```

## 代码结构

```text
lib/
  main.dart                       应用入口、文件读取与页面状态
  models/project.dart             项目 / 任务模型、MPP / MSPDI 导入和 CSV 导出
  services/                       异步导入、本地解析器桥接和 Web 回退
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

MPP 解析库为 LGPL-2.1-or-later，作为可替换的独立 JAR 打包；发行包附依赖许可证和对应源码。Java 运行时保留原始 legal 通知。

Windows 安装包使用 Inno Setup 简体中文语言文件 `packaging/ChineseSimplified.isl`（非官方翻译，Inno Setup 安装时不会自带），其许可证见 `packaging/LICENSE-InnoSetup.txt`。
