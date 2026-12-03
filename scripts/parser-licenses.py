#!/usr/bin/env python3
"""Include library notices and corresponding Java library source artifacts."""
import json
from pathlib import Path
import sys
import urllib.request
import zipfile
import xml.etree.ElementTree as ET

output = Path(sys.argv[1])
licenses = output / 'licenses'
sources = output / 'sources'
licenses.mkdir(exist_ok=True)
sources.mkdir(exist_ok=True)
manifest = []
for jar in sorted((output / 'lib').glob('*.jar')):
    with zipfile.ZipFile(jar) as archive:
        metadata = [n for n in archive.namelist() if n.startswith('META-INF/maven/') and n.endswith('/pom.properties')]
        if not metadata:
            # Older dependencies may only include a pom.xml or no Maven metadata.
            artifact, version = jar.stem.rsplit('-', 1)
            groups = {'SparseBitSet': 'com.zaxxer', 'commons-logging': 'commons-logging',
                      'commons-math3': 'org.apache.commons', 'poi': 'org.apache.poi'}
            group = groups.get(artifact)
            if not group:
                raise SystemExit(f'缺少依赖 Maven 元数据：{jar.name}')
            props = dict(groupId=group, artifactId=artifact, version=version)
        else:
            text = archive.read(metadata[0]).decode()
            props = dict(line.split('=', 1) for line in text.splitlines() if '=' in line and not line.startswith('#'))
        for name in archive.namelist():
            if name.endswith('/') or not name.upper().startswith('META-INF/'):
                continue
            if any(token in name.upper() for token in ['LICENSE', 'NOTICE', 'COPYING']):
                dest = licenses / jar.stem / name.removeprefix('META-INF/')
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(archive.read(name))
        group, artifact, version = props['groupId'], props['artifactId'], props['version']
        base = f"{group.replace('.', '/')}/{artifact}/{version}/{artifact}-{version}"
        source_url = f'https://repo.maven.apache.org/maven2/{base}-sources.jar'
        source = sources / f'{artifact}-{version}-sources.jar'
        if not source.exists():
            urllib.request.urlretrieve(source_url, source)
        if not zipfile.is_zipfile(source):
            raise SystemExit(f'无效的依赖源码：{source.name}')
        pom = licenses / jar.stem / 'pom.xml'
        pom.parent.mkdir(parents=True, exist_ok=True)
        urllib.request.urlretrieve(f'https://repo.maven.apache.org/maven2/{base}.pom', pom)
        manifest.append({'library': jar.name, 'coordinates': f'{group}:{artifact}:{version}', 'source': source_url})
(licenses / 'dependency-sources.json').write_text(json.dumps(manifest, indent=2) + '\n')
(licenses / 'README.txt').write_text('''MPXJ is distributed unmodified under LGPL-2.1-or-later.
It is dynamically loaded from lib/mpxj-16.11.0.jar and can be replaced.
Corresponding library source artifacts are included in ../sources/.
Each dependency retains its license and notice files here; Maven metadata lists source locations.
The bundled Java runtime retains its original legal/ notices (GPLv2 with Classpath Exception).
Temurin source/build information is in JAVA-release.txt and https://github.com/adoptium/temurin21-binaries.
ProjectViewer parser wrapper sources and Maven build file are included in ../source/.
''')
