#!/usr/bin/env python3
"""Test cold file opens and D-Bus forwarding without changing user preferences."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('binary', type=Path)
parser.add_argument('--in-session', action='store_true', help=argparse.SUPPRESS)
args = parser.parse_args()
if not args.in_session:
    # The session bus also starts portal helpers. Isolate their environment as
    # well as the app's, and start Xvfb before D-Bus so helpers use that display.
    with tempfile.TemporaryDirectory(prefix='projectviewer-session-') as temp:
        session_env = os.environ.copy()
        session_env.pop('WAYLAND_DISPLAY', None)
        for key, folder in (('XDG_DATA_HOME', 'data'), ('XDG_CONFIG_HOME', 'config'),
                            ('XDG_CACHE_HOME', 'cache'), ('XDG_RUNTIME_DIR', 'runtime')):
            directory = Path(temp) / folder
            directory.mkdir(mode=0o700)
            session_env[key] = str(directory)
        session_env.update(GDK_BACKEND='x11', GIO_USE_VFS='local', NO_AT_BRIDGE='1',
                           XDG_CURRENT_DESKTOP='X-Generic')
        sys.exit(subprocess.call(['xvfb-run', '-a', 'dbus-run-session', '--',
                                 sys.executable, __file__, str(args.binary.resolve()),
                                 '--in-session'], env=session_env))
with tempfile.TemporaryDirectory(prefix='projectviewer-open-') as temp:
    work = Path(temp)
    env = os.environ.copy()
    for key in ('LD_LIBRARY_PATH', 'WAYLAND_DISPLAY', 'PROJECTVIEWER_SMOKE_TEST'):
        env.pop(key, None)
    runtime = work / 'runtime'
    runtime.mkdir(mode=0o700)
    env.update(GDK_BACKEND='x11', LIBGL_ALWAYS_SOFTWARE='1',
               XDG_RUNTIME_DIR=str(runtime), GIO_USE_VFS='local', NO_AT_BRIDGE='1',
               XDG_DATA_HOME=str(work / 'data'), XDG_CONFIG_HOME=str(work / 'config'),
               XDG_CACHE_HOME=str(work / 'cache'),
               PROJECTVIEWER_PARSER_DIR=str(args.binary.resolve().parent / 'parser'))
    if not Path(env['PROJECTVIEWER_PARSER_DIR']).is_dir():
        env['PROJECTVIEWER_PARSER_DIR'] = str(ROOT / 'build/mpp-parser')
    xml = work / '中文 项目.xml'
    mpp = work / '中文 项目.MPP'
    shutil.copy2(ROOT / 'assets/examples/sample-project.xml', xml)
    shutil.copy2(ROOT / 'test/fixtures/mpp/project2019.mpp', mpp)
    with (work / 'app.log').open('w+') as log:
        process = subprocess.Popen([str(args.binary.resolve()), str(xml)], env=env,
                                   stdout=log, stderr=subprocess.STDOUT)
        def wait_for_document(path):
            deadline = time.monotonic() + 30
            while time.monotonic() < deadline:
                if process.poll() is not None:
                    raise RuntimeError(f'Primary application exited: {process.returncode}')
                for prefs in (work / 'data').rglob('shared_preferences.json'):
                    try:
                        raw = json.loads(prefs.read_text())
                        documents = json.loads(raw['flutter.recent_documents_v1'])
                        if documents[0]['path'] == str(path):
                            assert documents[0]['taskCount'] > 0
                            return
                    except (ValueError, KeyError, IndexError):
                        pass
                time.sleep(0.05)
            log.seek(0)
            raise RuntimeError(f'File was not parsed: {path.name}\n{log.read()}')
        try:
            wait_for_document(xml)
            print('Cold open: XML path with spaces and Chinese characters passed.')
            start = time.monotonic()
            subprocess.run([str(args.binary.resolve()), mpp.as_uri()], env=env,
                           check=True, timeout=10)
            forwarded_ms = (time.monotonic() - start) * 1000
            wait_for_document(mpp)
            print(f'Existing window: MPP URI forwarded in {forwarded_ms:.1f} ms and parsed.')
            # Exercise the same desktop Exec placeholder used by Open With.
            desktop = work / 'projectviewer.desktop'
            entry = (ROOT / 'packaging/com.projectviewer.projectviewer.desktop').read_text()
            entry = '\n'.join(line for line in entry.splitlines()
                              if not line.startswith('TryExec=')) + '\n'
            executable = str(args.binary.resolve()).replace('\\', '\\\\').replace('"', '\\"')
            desktop.write_text(entry.replace('/usr/bin/projectviewer', f'"{executable}"'))
            subprocess.run(['gio', 'launch', str(desktop), xml.as_uri()],
                           env=env, check=True, timeout=10)
            wait_for_document(xml)
            print('Desktop entry: GIO launch opened the selected file in the existing window.')
            subprocess.run([str(args.binary.resolve())], env=env, check=True, timeout=10)
            assert process.poll() is None
            print('Repeated activation reused the running application.')
        finally:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
