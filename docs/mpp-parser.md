# 本地 MPP 解析接入

## 架构

`ProjectImporter.read(bytes, name)` 分流 XML 和 MPP / MPT。XML 在 Dart isolate 中解析；MPP 经条件导入的 IO 桥接启动独立 Java 进程。Web 使用 stub，不尝试启动进程，也不上传文件。

Java 包 `native/mpp-parser` 直接使用 `MPPReader`，尊重密码保护，关闭 presentation 数据读取，不通过 UniversalProjectReader 推断其他格式，不展开外部子项目。输入校验 OLE 魔数；解析结果写入版本化 JSON。

Dart 校验 JSON schemaVersion、任务 ID、日期和任务数量后映射到 `ProjectTask`。解析结果包含显示 ID 及写入使用的内部任务 UID；仅经本地授权写入器检查的 `.mpp` 才能编辑。

## 数据字段

- 任务 ID（不是内部 UniqueID）、名称、起止日期、层级、汇总、里程碑。
- 完成百分比、文件保存的关键任务标志、备注、资源名称。
- 实际工期（按文件工作日单位转换，显示为天）。
- 前置任务 ID、FS / SS / FF / SF 类型和延迟工作日。
- 文件保存的默认基线开始和完成日期。

日期在界面按天展示，暂不显示时分。依赖线匹配对应的开始 / 完成端点，不重新计算延迟或排程。MPP 中未排程、无有效起止日期的任务计入跳过数量并通知，不虚构日期。

## 运行与构建

```bash
./scripts/build-mpp-parser.sh
flutter run -d linux
```

脚本使用 Maven 和 JDK 21，生成 `build/mpp-parser/`。精简 Java 运行时包含 `jdk.charsets`，确保 MPP 的 MacRoman、中文等字符集可用。

Linux 发行包包含 `parser/projectviewer-mpp-parser.jar`、`parser/lib/*.jar` 和 `parser/runtime/bin/java`。桥接首先查找可执行文件同目录下的 parser；开发环境回退到当前工作区 `build/mpp-parser`。测试或部署可用 `PROJECTVIEWER_PARSER_DIR` 指定目录。

macOS 的 `.app` 把 parser 放在 `Contents/Resources/parser` 而不是可执行文件旁边：`codesign` 会把 `Contents/MacOS` 下的每个子目录都当作嵌套 bundle，遇到只装许可证文本的普通目录就会报 `bundle format unrecognized`。桥接在 macOS 上因此优先查找 `Contents/Resources/parser`，再回退到旧位置。

```bash
./scripts/build-linux.sh
flutter test
```

解析器版本固定 MPXJ 16.11.0。MPXJ 未修改，以独立可替换 JAR 分发。发行包附 MPXJ LGPL 许可证、第三方 NOTICE / LICENSE、对应源码 JAR，以及 ProjectViewer 桥接源码和 pom.xml。

## 原文件写回（可选）

读取仍使用 MPXJ。可选写入器通过 [Aspose.Tasks for Java](https://docs.aspose.com/tasks/java/licensing/#mpp-write-support) 修改完整项目，使用的是原生 MPP 格式。默认安装包不含商业 JAR 或许可证；未经授权的评估版不能写入 MPP。请从厂商获取适用的 JAR 和有效许可证，不要把 JAR 或许可证放进发布包或提交到仓库。

1. 在 Linux、macOS 或 Windows 桌面版的欢迎页点击「设置」，打开「MPP 写入设置」。
2. 分别选择 Aspose.Tasks for Java 的主 JAR（`.jar`）和有效许可证（`.lic`），也可以把文件单独或一起拖入弹窗。请选择来自厂商的 JAR，并将两个文件放在长期可访问的本地目录。
3. 点击「保存」后打开项目，无需重启。应用只保存路径；组件和许可证在打开适用的 MPP 时检查。如果文件已移动，返回欢迎页的「设置」重新选择。要恢复默认只读，在设置中点击「清除配置」再保存。

旧的启动环境变量不再用于应用配置，升级后请在欢迎页设置一次。配置缺失或不可用时，项目仍可只读打开，并显示原因。

- 仅尝试写入通过预检的本地 `.mpp`（Project 2010 或更新版本使用的 MPP14 二进制格式）。旧格式、模板 `.mpt`、XML、示例、Web、受保护的文件和带外部项目的文件不提供写回。
- 「新增任务」可选普通任务或汇总任务。普通任务可放在顶层或已有汇总下，也可在详情中调整归属；移走最后一个子任务时，原汇总可能转为普通任务。新建汇总时需同时新建第一条子任务，或将现有普通任务归入该汇总。汇总的计划区间和完成进度从子任务推导，不直接编辑。
- 可为任务选择已有资源，或按名称创建本地资源并分配。解除分配不会从项目删除资源，不会重命名其他任务的资源，也不允许移除含实际工时、成本或基线记录的分配。可添加、修改和移除前置关系，设置 FS / SS / FF / SF 与提前量（负数）或延迟（正数）。禁止自身依赖、重复关系和层级依赖循环。
- 不修改工作日历、基线或全局重排后继任务。对部分已开始或已完成的任务，新增资源可能被回读校验拒绝，以免写入不一致的实际工时记录。删除需要确认，且不允许删除汇总任务、含子任务的任务或仍被后继引用的任务。
- 新增、编辑或删除任务后保存，会生成同卷临时 MPP，由 MPXJ 回读验证目标任务及关键未编辑数据；检查原件指纹、文件锁与写权限后，原子替换原 MPP 文件。回读失败会提示是无法读取临时文件，还是哪一类数据未通过校验；两种情况都不会覆盖原文件。文件系统不支持原子替换时会报错，不截断原文件。文件锁不能阻止所有外部程序的非协作写入，保存前应关闭在其他应用中打开的项目。
- 保存不会自动创建备份，也不会清理已有备份。如需保留旧版本，请在编辑前手动复制原文件。请先用项目副本验证写入；回读校验覆盖已检查的字段，不保证第三方库对全部 MPP 特性无损。

## 安全与失败处理

输入最大 200 MB、100000 个可显示任务、层级最多 128；进程堆上限 512 MB、超时 90 秒、JSON 输出最大 64 MB。使用参数数组启动，不拼接 shell 命令。临时文件名固定在新建隔离目录内，不使用用户文件名构造路径，失败 / 超时后终止进程并清理目录。

解析错误、空文件、损坏文件、密码保护、组件缺失和平台不支持均提示原因。不输出文件内容或解析堆栈到界面。正常读取不修改源文件，读取和写回均不上传文件。

## 测试样本

`test/fixtures/mpp` 使用 MPXJ 官方仓库的合成测试项目，来源 commit 和文件路径记载于同目录 README。不是用户项目数据。

Java 测试验证 Microsoft Project 2000 / 2019、资源、依赖、基线、密码保护、回读校验及原路径提交。Dart 组件测试覆盖两个任务视图和编辑表单；配置有效授权后，用下面的命令验证打包运行时能在真实样本副本上新增、编辑、删除任务并重新打开原路径，且不会生成新备份：

```bash
mvn -B -f native/mpp-parser/pom.xml test
flutter test --no-pub test/mpp_write_integration_test.dart test/mpp_task_options_integration_test.dart
```

如需运行真实写入测试，可用 `PROJECTVIEWER_ASPOSE_JAR` 和 `PROJECTVIEWER_ASPOSE_LICENSE` 传入测试用的本地文件路径；未设置时跳过，配置无效会报错。这两个变量只供测试，不影响应用设置。将对应 Linux、macOS 或 Windows 构建用于项目原件前，应在该平台上用测试副本验证，并用 Microsoft Project 复核所需功能。
