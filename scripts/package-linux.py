#!/usr/bin/env python3
"""Create a relocatable Flutter Linux bundle and a Debian desktop package."""
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
BUNDLE = ROOT / 'build/linux/x64/release/bundle'
DIST = ROOT / 'dist'
version_match = re.search(r'^version:\s*([^+\s]+)', (ROOT / 'pubspec.yaml').read_text(), re.M)
if version_match is None:
    raise SystemExit('pubspec.yaml 未提供版本号。')
VERSION = version_match.group(1)
if platform.machine() != 'x86_64':
    raise SystemExit('此打包配置面向 Linux x86_64。')
if not (BUNDLE / 'projectviewer').is_file():
    raise SystemExit('请先运行 flutter build linux --release。')
DIST.mkdir(exist_ok=True)
PORTABLE = DIST / f'ProjectViewer-{VERSION}-linux-x64'
# Build a fresh bundle: Java legal files are read-only and must not be overwritten.
if PORTABLE.exists():
    PORTABLE.rename(ROOT / 'build' / f'{PORTABLE.name}.previous-{time.time_ns()}')
shutil.copytree(BUNDLE, PORTABLE, dirs_exist_ok=True)
PARSER = ROOT / 'build/mpp-parser'
if not (PARSER / 'runtime/bin/java').is_file():
    raise SystemExit('请先运行 scripts/build-mpp-parser.sh，打包需要内置 MPP 解析器。')
shutil.copytree(PARSER, PORTABLE / 'parser', dirs_exist_ok=True, ignore=shutil.ignore_patterns('runtime.previous.*'))
shutil.copytree(ROOT / 'native/mpp-parser/src', PORTABLE / 'parser/source/src', dirs_exist_ok=True)
shutil.copy2(ROOT / 'native/mpp-parser/pom.xml', PORTABLE / 'parser/source/pom.xml')
shutil.copy2(ROOT / 'LICENSE', PORTABLE / 'LICENSE')
shutil.copy2(ROOT / 'assets/fonts/LICENSE.txt', PORTABLE / 'FONT-LICENSE.txt')
shutil.copy2(ROOT / 'web/icons/Icon-512.png', PORTABLE / 'projectviewer.png')
shutil.copy2(ROOT / 'assets/examples/sample-project.xml', PORTABLE / 'sample-project.xml')
(PORTABLE / 'README.txt').write_text(f'''ProjectViewer {VERSION} — Linux x86_64 桌面版

本包在 Ubuntu 26.04 x86_64 上构建和启动验证。
运行 ./projectviewer，无需 Flutter SDK，不需要管理员权限。
可在文件管理器中双击 projectviewer；若系统不允许执行脚本，使用终端运行。
请保留 projectviewer、lib、data 的相对目录，不要只复制可执行文件。

进入软件后点击「查看示例项目」体验甘特图和任务表。
选择 sample-project.xml 可验证文件导入。
支持直接打开 MPP / MPT 及 XML（MSPDI），MPP 使用内置 MPXJ 和 Java 本地解析。
受密码保护的文件暂不支持；MPX 格式尚未接入。
程序只读，不会修改或上传项目文件。

运行需要系统 GTK 3、GLib 和图形驱动，版本最低要求见 .deb 的 Depends。
此包仅验证当前 Ubuntu 26.04，不保证旧版 Linux 发行版兼容。
''')

# Fail early if any library is unresolved using the system runtime, not cached dev libraries.
env = os.environ.copy()
env.pop('LD_LIBRARY_PATH', None)
for binary in [PORTABLE / 'projectviewer', *sorted((PORTABLE / 'lib').glob('*.so'))]:
    result = subprocess.run(['ldd', str(binary)], text=True, capture_output=True, env=env)
    if 'not found' in result.stdout + result.stderr:
        raise SystemExit(f'运行库缺失：{binary}\n{result.stdout}{result.stderr}')

DEB = DIST / f'projectviewer_{VERSION}_amd64.deb'
with tempfile.TemporaryDirectory(prefix='projectviewer-deb-') as temp:
    work = Path(temp)
    stage = work / 'package'
    app = stage / 'opt/projectviewer'
    shutil.copytree(PORTABLE, app)
    (stage / 'DEBIAN').mkdir()
    (stage / 'usr/bin').mkdir(parents=True)
    (stage / 'usr/bin/projectviewer').write_text('#!/bin/sh\nexec /opt/projectviewer/projectviewer "$@"\n')
    (stage / 'usr/bin/projectviewer').chmod(0o755)
    desktop_dir = stage / 'usr/share/applications'
    desktop_dir.mkdir(parents=True)
    shutil.copy2(ROOT / 'packaging/com.projectviewer.projectviewer.desktop', desktop_dir)
    mime_dir = stage / 'usr/share/mime/packages'
    mime_dir.mkdir(parents=True)
    shutil.copy2(ROOT / 'packaging/com.projectviewer.projectviewer.xml', mime_dir)
    for hook in ['postinst', 'postrm']:
        target = stage / 'DEBIAN' / hook
        shutil.copy2(ROOT / 'packaging' / hook, target)
        target.chmod(0o755)
    icons = stage / 'usr/share/icons/hicolor/512x512/apps'
    icons.mkdir(parents=True)
    shutil.copy2(ROOT / 'web/icons/Icon-512.png', icons / 'projectviewer.png')
    docs = stage / 'usr/share/doc/projectviewer'
    docs.mkdir(parents=True)
    shutil.copy2(ROOT / 'LICENSE', docs / 'copyright')
    if shutil.which('desktop-file-validate'):
        subprocess.run(['desktop-file-validate', str(desktop_dir / 'com.projectviewer.projectviewer.desktop')], check=True)

    (work / 'debian').mkdir()
    (work / 'debian/control').write_text('''Source: projectviewer
Section: utils
Priority: optional
Maintainer: ProjectViewer Maintainers <noreply@projectviewer.local>

Package: projectviewer
Architecture: amd64
Description: Read-only Microsoft Project file viewer
''')
    binaries = [app / 'projectviewer', *sorted((app / 'lib').glob('*.so'))]
    result = subprocess.run(['dpkg-shlibdeps', '-O', '--ignore-missing-info', '--warnings=0',
                             '-l' + str(app / 'lib'), *map(str, binaries)],
                            cwd=work, text=True, capture_output=True, env=env, check=True)
    dependency_match = re.search(r'^shlibs:Depends=(.+)$', result.stdout, re.M)
    if dependency_match is None:
        raise SystemExit('无法生成 .deb 运行依赖。')
    dependencies = dependency_match.group(1)
    installed_size = sum(p.stat().st_size for p in stage.rglob('*') if p.is_file()) // 1024
    (stage / 'DEBIAN/control').write_text(f'''Package: projectviewer
Version: {VERSION}
Section: utils
Priority: optional
Architecture: amd64
Maintainer: ProjectViewer Maintainers <noreply@projectviewer.local>
Installed-Size: {installed_size}
Depends: {dependencies}, shared-mime-info, desktop-file-utils
Description: ProjectViewer read-only Microsoft Project file viewer
 Flutter desktop app with welcome page, Gantt chart, and task table.
 Supports offline Microsoft Project MPP/MPT/XML import and CSV export.
''')
    checksums = []
    for path in sorted(stage.rglob('*')):
        if path.is_file() and 'DEBIAN' not in path.relative_to(stage).parts:
            checksums.append(f'{hashlib.md5(path.read_bytes()).hexdigest()}  {path.relative_to(stage)}')
    (stage / 'DEBIAN/md5sums').write_text('\n'.join(checksums) + '\n')
    subprocess.run(['dpkg-deb', '--root-owner-group', '-Zxz', '--build', str(stage), str(DEB)], check=True)

ARCHIVE = DIST / f'ProjectViewer-{VERSION}-linux-x64.tar.gz'
with tarfile.open(ARCHIVE, 'w:gz') as archive:
    archive.add(PORTABLE, arcname=PORTABLE.name)
(DIST / 'SHA256SUMS').write_text(''.join(
    f'{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n'
    for path in [ARCHIVE, DEB]
))
(DIST / 'build-info.json').write_text(json.dumps({
    'application': 'ProjectViewer', 'version': VERSION,
    'platform': platform.platform(), 'architecture': 'x86_64',
    'portable': PORTABLE.name, 'archive': ARCHIVE.name, 'deb': DEB.name,
    'runtime_dependencies': dependencies, 'mpp_parser': 'MPXJ 16.11.0', 'bundled_java': True,
}, ensure_ascii=False, indent=2) + '\n')
for path in [PORTABLE / 'projectviewer', ARCHIVE, DEB]:
    print(path)
