# Linux 桌面版交付

## 当前系统与产物

- 发布工作流：Ubuntu 24.04 x86_64；本地原生构建及渲染验证环境为 Ubuntu 26.04.1 LTS。
- Flutter：3.50.1；Dart：3.14.0。
- 构建方式：`flutter build linux --release`，原生 GTK 3 桌面应用，不依赖浏览器或 Web 服务。
- 默认窗口：1200 × 760（逻辑像素），启动时优先恢复上次关闭前的普通窗口尺寸，并限制在当前屏幕工作区内；最小尺寸为 640 × 480（屏幕工作区更小时随之缩小）。标题 ProjectViewer，背景沿用界面设计的浅灰色。Linux 桌面版隐藏系统标题栏，不再额外绘制独立窗口标题栏；最小化、最大化 / 还原和关闭按钮直接放在欢迎页或工作区现有顶栏中，拖动与窗口操作由 GTK 原生接口处理。
- 普通窗口四角采用 12 个逻辑像素的圆角，欢迎页和工作区共用；最大化或全屏时恢复直角，还原后重新应用圆角。X11 同步裁剪原生窗口形状与鼠标输入区域；Wayland 使用透明背景和 Flutter 外层裁剪，输入区域与圆角对齐。Windows 11 通过 DWM 请求系统原生圆角，旧版 Windows 保留系统默认外观。

产物均位于仓库的 `dist/`（已加入 Git 忽略规则）：

| 产物 | 用途 |
| --- | --- |
| `ProjectViewer-0.0.3-linux-x64/projectviewer` | 直接启动程序 |
| `ProjectViewer-0.0.3-linux-x64.tar.gz` | 完整的可搬移便携目录 |
| `projectviewer_0.0.3_amd64.deb` | Ubuntu / Debian 格式安装包 |
| `SHA256SUMS` | SHA-256 文件校验 |
| `build-info.json` | 构建系统、版本与运行库依赖 |

便携版应保留 `projectviewer`、`lib/`、`data/` 的相对目录。运行时通过 `$ORIGIN/lib` 定位包内 Flutter 引擎和插件库，不需要 SDK 或缓存工具链。包内另附可导入的 `sample-project.xml`、图标及许可证。

`.deb` 安装包会提供命令行启动器、应用菜单入口和 MPP / MPT / XML 的“打开方式”入口。安装包声明的运行依赖由 `dpkg-shlibdeps` 分析生成；安装不会包含开发编译器。此次未执行系统安装，不会修改现有应用菜单。

## 构建

```bash
./scripts/build-linux.sh
```

构建脚本使用 `PATH` 中的 Flutter，也可通过 `FLUTTER_BIN` 指定 Flutter 可执行文件。Linux 桌面构建需要 Clang、CMake、Ninja、pkg-config、GTK 3 和 LZMA 开发库；也可用 `PROJECTVIEWER_TOOLCHAIN` 指定已准备好的本地工具链。

构建工具链只在构建时使用，发行包不依赖开发工具目录。

## 验证

```bash
./scripts/smoke-linux.sh
./scripts/smoke-linux.sh dist/ProjectViewer-0.0.3-linux-x64/projectviewer
python3 scripts/test-window-geometry-linux.py dist/ProjectViewer-0.0.3-linux-x64/projectviewer
cd dist && sha256sum -c SHA256SUMS
```

启动测试在 Xvfb 虚拟显示器中运行原生桌面二进制，使用系统运行库，不依赖构建缓存的 `LD_LIBRARY_PATH`。只有 Flutter 实际绘制首帧后输出 `PROJECTVIEWER_FIRST_FRAME_RENDERED` 并正常退出，测试才通过。测试不会在用户桌面打开窗口，也不会修改文件。

窗口尺寸回归测试另需 `xdotool`、libX11 和 `dbus-run-session`，使用独立的 XDG 配置和显示环境，验证调整尺寸、点击关闭、系统关闭请求、配置写入与重启恢复，以及异常配置和屏幕范围限制。实际使用时，正常关闭会将尺寸保存到 `$XDG_CONFIG_HOME/projectviewer/window.ini`（默认 `~/.config/projectviewer/window.ini`）；下次从工程目录或其他目录启动同一应用都会读取该配置。

已检查：

- 桌面 Release 编译成功。
- 所有 ELF 运行库可解析，无 `not found`。
- 原生窗口首帧渲染成功，测试进程正常退出。
- 便携包与 `.deb` 包内容和 SHA-256 校验通过。
- 应用菜单 `.desktop` 文件通过 `desktop-file-validate`。
- Flutter 静态分析及21 项 Flutter / Dart 导入与界面测试、5 项 Java 解析器测试通过。

## 范围与兼容

GitHub Release 中的 Linux 包由 Ubuntu 24.04 x86_64 runner 构建；较旧发行版兼容性不作保证。系统需提供 GTK 3、GLib 和可用图形驱动；最低软件包版本见 `.deb` 的 Depends。

桌面版新增 MPP / MPT 本地解析，使用包内 parser/ 下的 MPXJ 和精简 Java 运行时。浏览器版仅支持 XML。MPX、密码输入和重新排程尚未接入。

构建现在还需要 Maven 和 JDK 21（jlink）。scripts/build-linux.sh 会先构建 Java 解析器并运行测试，再生成 Flutter 桌面程序。发行包附解析依赖许可证及源码 JAR，不需要用户另装 Java。

## Tag 发布

推送与 `pubspec.yaml` 版本一致的 `v*` tag 后，`.github/workflows/release.yml` 会并行构建 Linux x64 和 Windows x64 包；全部成功后将安装包、便携包和校验文件附加到对应 GitHub Release。Windows 安装程序由 Inno Setup 6 生成，且发行包内包含为 Windows 构建的 MPP 解析器与 Java 运行时。

## 启动与文件关联

欢迎页使用从原字体生成的 ProjectViewerUI 子集（两个字重合计约 330 KB）；最近文件记录和外部文件请求在首帧实际渲染后处理。有最近记录或打开项目时，再启用完整的 NotoSansSC 字体回退，保留任意任务名称所需的中文字形。修改界面文字后可使用 `fonttools==4.69.1` 运行 `python3 scripts/subset-ui-fonts.py` 重新生成子集；字体原始文件和许可证仍随应用提供。

Linux 使用 GtkApplication 的文件打开协议。首次从文件管理器打开项目时，请求会暂存到 Flutter 接收通道就绪；再次启动应用或打开其他项目时，复用已有窗口和 Flutter 引擎。命令行也支持 `projectviewer "/path/to/项目.mpp"`。

桌面入口声明 `MimeType` 并使用 `Exec=/usr/bin/projectviewer %f` 传入选中文件。安装包在 `/usr/share/mime/packages/` 安装 Microsoft Project 的 MIME 定义，避免系统把 MPP 扩展名仅识别为 Musepack 音频；安装和卸载脚本刷新 MIME 与桌面应用缓存。此操作只注册可用的“打开方式”，不设置默认应用。

文件关联和真实导入验证（独立 XDG 数据目录、独立 D-Bus 会话和 Xvfb，不写入用户最近记录）：

```bash
python3 scripts/test-linux-packaging.py --deb dist/projectviewer_0.0.3_amd64.deb
python3 scripts/smoke-file-open-linux.py dist/ProjectViewer-0.0.3-linux-x64/projectviewer
python3 scripts/benchmark-startup-linux.py dist/ProjectViewer-0.0.3-linux-x64/projectviewer --runs 9
```

验证覆盖 MPP / 大写 MPP / MPT 的 MIME 识别、GIO 应用列表、deb 缓存更新脚本、中文及空格文件名、XML 启动导入、运行中 MPP URI 导入，以及通过桌面入口再次打开文件。发布工作流会执行文件关联和导入测试。

2026-12-03 本机 Release 对比：在同一 Xvfb、软件渲染环境下各测 9 次，从创建进程到原生首帧信号的中位数由 241.9 ms 降至 214.8 ms，约缩短 11%。机器文件缓存未清空，这不是磁盘冷缓存结果，也不代表所有桌面环境的启动时间。运行中应用接收另一个 MPP 文件的进程转交约为 29 ms，文件解析时间另计。

若重装相同版本号的本地 deb，请先关闭旧应用，再执行（按实际路径替换）：

```bash
sudo apt install --reinstall ./dist/projectviewer_0.0.3_amd64.deb
```
