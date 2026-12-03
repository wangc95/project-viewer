# Linux 桌面版交付

## 当前系统与产物

- 发布工作流：Ubuntu 24.04 x86_64；本地原生构建及渲染验证环境为 Ubuntu 26.04.1 LTS。
- Flutter：3.50.1；Dart：3.14.0。
- 构建方式：`flutter build linux --release`，原生 GTK 3 桌面应用，不依赖浏览器或 Web 服务。
- 默认窗口：1440 × 1018，标题 ProjectViewer，背景沿用界面设计的浅灰色。Linux 桌面版隐藏系统标题栏，不再额外绘制独立窗口标题栏；最小化、最大化 / 还原和关闭按钮直接放在欢迎页或工作区现有顶栏中，拖动与窗口操作由 GTK 原生接口处理。

产物均位于仓库的 `dist/`（已加入 Git 忽略规则）：

| 产物 | 用途 |
| --- | --- |
| `ProjectViewer-0.2.0-linux-x64/projectviewer` | 直接启动程序 |
| `ProjectViewer-0.2.0-linux-x64.tar.gz` | 完整的可搬移便携目录 |
| `projectviewer_0.2.0_amd64.deb` | Ubuntu / Debian 格式安装包 |
| `SHA256SUMS` | SHA-256 文件校验 |
| `build-info.json` | 构建系统、版本与运行库依赖 |

便携版应保留 `projectviewer`、`lib/`、`data/` 的相对目录。运行时通过 `$ORIGIN/lib` 定位包内 Flutter 引擎和插件库，不需要 SDK 或缓存工具链。包内另附可导入的 `sample-project.xml`、图标及许可证。

`.deb` 安装包会提供命令行启动器和应用菜单入口。安装包声明的运行依赖由 `dpkg-shlibdeps` 分析生成；安装不会包含开发编译器。此次未执行系统安装，不会修改现有应用菜单。

## 构建

```bash
./scripts/build-linux.sh
```

构建脚本使用 `PATH` 中的 Flutter，也可通过 `FLUTTER_BIN` 指定 Flutter 可执行文件。Linux 桌面构建需要 Clang、CMake、Ninja、pkg-config、GTK 3 和 LZMA 开发库；也可用 `PROJECTVIEWER_TOOLCHAIN` 指定已准备好的本地工具链。

构建工具链只在构建时使用，发行包不依赖开发工具目录。

## 验证

```bash
./scripts/smoke-linux.sh
./scripts/smoke-linux.sh dist/ProjectViewer-0.2.0-linux-x64/projectviewer
cd dist && sha256sum -c SHA256SUMS
```

启动测试在 Xvfb 虚拟显示器中运行原生桌面二进制，使用系统运行库，不依赖构建缓存的 `LD_LIBRARY_PATH`。只有 Flutter 实际绘制首帧后输出 `PROJECTVIEWER_FIRST_FRAME_RENDERED` 并正常退出，测试才通过。测试不会在用户桌面打开窗口，也不会修改文件。

已检查：

- 桌面 Release 编译成功。
- 所有 ELF 运行库可解析，无 `not found`。
- 原生窗口首帧渲染成功，测试进程正常退出。
- 便携包与 `.deb` 包内容和 SHA-256 校验通过。
- 应用菜单 `.desktop` 文件通过 `desktop-file-validate`。
- Flutter 静态分析及15 项 Flutter / Dart 导入与界面测试、5 项 Java 解析器测试通过。

## 范围与兼容

GitHub Release 中的 Linux 包由 Ubuntu 24.04 x86_64 runner 构建；较旧发行版兼容性不作保证。系统需提供 GTK 3、GLib 和可用图形驱动；最低软件包版本见 `.deb` 的 Depends。

桌面版新增 MPP / MPT 本地解析，使用包内 parser/ 下的 MPXJ 和精简 Java 运行时。浏览器版仅支持 XML。MPX、密码输入和重新排程尚未接入。

构建现在还需要 Maven 和 JDK 21（jlink）。scripts/build-linux.sh 会先构建 Java 解析器并运行测试，再生成 Flutter 桌面程序。发行包附解析依赖许可证及源码 JAR，不需要用户另装 Java。

## Tag 发布

推送与 `pubspec.yaml` 版本一致的 `v*` tag 后，`.github/workflows/release.yml` 会并行构建 Linux x64 和 Windows x64 包；全部成功后将安装包、便携包和校验文件附加到对应 GitHub Release。Windows 安装程序由 Inno Setup 6 生成，且发行包内包含为 Windows 构建的 MPP 解析器与 Java 运行时。
