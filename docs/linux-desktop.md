# Linux 桌面版交付

## 当前系统与产物

- 系统：Ubuntu 26.04.1 LTS，x86_64。
- Flutter：3.50.1；Dart：3.14.0。
- 构建方式：`flutter build linux --release`，原生 GTK 3 桌面应用，不依赖浏览器或 Web 服务。
- 默认窗口：1440 × 1018，标题 ProjectLens，背景沿用界面设计的浅灰色。

产物均位于仓库的 `dist/`（已加入 Git 忽略规则）：

| 产物 | 用途 |
| --- | --- |
| `ProjectLens-0.1.0-linux-x64/projectlens` | 直接启动程序 |
| `ProjectLens-0.1.0-linux-x64.tar.gz` | 完整的可搬移便携目录 |
| `projectlens_0.1.0_amd64.deb` | Ubuntu / Debian 格式安装包 |
| `SHA256SUMS` | SHA-256 文件校验 |
| `build-info.json` | 构建系统、版本与运行库依赖 |

便携版应保留 `mpp_viewer`、`lib/`、`data/` 的相对目录。运行时通过 `$ORIGIN/lib` 定位包内 Flutter 引擎和插件库，不需要 SDK 或缓存工具链。包内另附可导入的 `sample-project.xml`、图标及许可证。

`.deb` 安装至 `/opt/projectlens`，提供 `/usr/bin/projectlens` 和应用菜单入口 `com.projectlens.mpp_viewer.desktop`。安装包声明的运行依赖由 `dpkg-shlibdeps` 分析生成；安装不会包含开发编译器。此次未执行系统安装，不会修改现有应用菜单。

## 构建

```bash
./scripts/build-linux.sh
```

脚本使用系统 Flutter，也可通过 `FLUTTER_BIN` 指定；如果系统未配置 Flutter，会尝试 `$HOME/.cache/projectlens-flutter/bin/flutter`。

由于当前执行环境无法提权，Clang、GTK 和 pkg-config 的开发软件包从当前系统 Ubuntu 软件源下载并校验后解压到 `$HOME/.cache/projectlens-linux-toolchain`。未执行 apt 安装。相关编译环境只在构建命令中生效，包内没有指向缓存目录的运行库依赖。

其他开发环境需要正常安装 Linux 构建依赖，或用 `PROJECTLENS_TOOLCHAIN` 指定已准备好的本地工具链。

## 验证

```bash
./scripts/smoke-linux.sh
./scripts/smoke-linux.sh dist/ProjectLens-0.1.0-linux-x64/mpp_viewer
cd dist && sha256sum -c SHA256SUMS
```

启动测试在 Xvfb 虚拟显示器中运行原生桌面二进制，使用系统运行库，不依赖构建缓存的 `LD_LIBRARY_PATH`。只有 Flutter 实际绘制首帧后输出 `PROJECTLENS_FIRST_FRAME_RENDERED` 并正常退出，测试才通过。测试不会在用户桌面打开窗口，也不会修改文件。

已检查：

- 桌面 Release 编译成功。
- 所有 ELF 运行库可解析，无 `not found`。
- 原生窗口首帧渲染成功，测试进程正常退出。
- 便携包与 `.deb` 包内容和 SHA-256 校验通过。
- 应用菜单 `.desktop` 文件通过 `desktop-file-validate`。
- Flutter 静态分析及现有 7 项测试通过。

## 范围与兼容

本包针对当前 Ubuntu 26.04 x86_64 构建并验证，不保证旧发行版兼容。系统需提供 GTK 3、GLib 和可用图形驱动；最低软件包版本见 `.deb` 的 Depends。

应用功能与 Web 版本一致：欢迎页、甘特图、任务表、XML（MSPDI）本地读取及 CSV 导出。MPP / MPT / MPX 二进制格式解析尚未接入。
