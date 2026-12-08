# 本地 MPP 解析接入

## 架构

`ProjectImporter.read(bytes, name)` 分流 XML 和 MPP / MPT。XML 在 Dart isolate 中解析；MPP 经条件导入的 IO 桥接启动独立 Java 进程。Web 使用 stub，不尝试启动进程，也不上传文件。

Java 包 `native/mpp-parser` 直接使用 `MPPReader`，尊重密码保护，关闭 presentation 数据读取，不通过 UniversalProjectReader 推断其他格式，不展开外部子项目。输入校验 OLE 魔数；解析结果写入版本化 JSON。

Dart 校验 JSON schemaVersion、任务 ID、日期、任务数量后映射到原有 ProjectTask。界面保留只读模式并展示实际工期、资源、层级、关键任务、默认基线及前置关系。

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

## 安全与失败处理

输入最大 200 MB、100000 个可显示任务、层级最多 128；进程堆上限 512 MB、超时 90 秒、JSON 输出最大 64 MB。使用参数数组启动，不拼接 shell 命令。临时文件名固定在新建隔离目录内，不使用用户文件名构造路径，失败 / 超时后终止进程并清理目录。

解析错误、空文件、损坏文件、密码保护、组件缺失和平台不支持均提示原因。不输出文件内容或解析堆栈到界面，不修改或上传源文件。

## 测试样本

`test/fixtures/mpp` 使用 MPXJ 官方仓库的合成测试项目，来源 commit 和文件路径记载于同目录 README。不是用户项目数据。

Java 测试验证 Microsoft Project 2000 / 2019 文件、资源、前置、层级、基线和密码保护；Dart 集成测试用实际打包的精简 Java 运行时读取 MPP，并验证同一项目出现在甘特图、任务表和详情中。

验证结果：15 项 Flutter/Dart 测试、5 项 Java 测试通过；Linux 和 Web Release 构建成功。从 .deb 解压到独立临时目录后，包内 Java 解析器仍能离线读取真实 MPP，不依赖系统 Java。
