#!/usr/bin/env python3
"""Verify desktop/MIME discovery in an isolated XDG data directory."""
import argparse
import io
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parent.parent
APP_ID = 'com.projectviewer.projectviewer'
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--deb', type=Path)
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='projectviewer-mime-') as temp:
    work = Path(temp)
    share = work / 'share'
    applications = share / 'applications'
    packages = share / 'mime/packages'
    applications.mkdir(parents=True)
    packages.mkdir(parents=True)
    env = os.environ.copy()
    env.update(XDG_DATA_HOME=str(share), XDG_CONFIG_HOME=str(work / 'config'),
               XDG_DATA_DIRS='/usr/local/share:/usr/share', LC_ALL='C')
    desktop_source = ROOT / f'packaging/{APP_ID}.desktop'
    desktop = applications / desktop_source.name
    text = desktop_source.read_text()
    assert 'Exec=/usr/bin/projectviewer %f\n' in text
    # Discovery must work even when the app isn't installed on the test host.
    desktop.write_text(text.replace('/usr/bin/projectviewer', '/bin/true'))
    shutil.copy2(ROOT / f'packaging/{APP_ID}.xml', packages)
    subprocess.run(['desktop-file-validate', str(desktop)], check=True)
    subprocess.run(['update-mime-database', str(share / 'mime')], env=env, check=True)
    subprocess.run(['update-desktop-database', str(applications)], env=env, check=True)
    for suffix in ('mpp', 'MPP', 'mpt'):
        document = work / f'中文 项目.{suffix}'
        shutil.copy2(ROOT / 'test/fixtures/mpp/project2019.mpp', document)
        result = subprocess.check_output(
            ['gio', 'info', '-a', 'standard::content-type', str(document)], env=env, text=True)
        assert 'standard::content-type: application/vnd.ms-project' in result, result
    for mime in ('application/vnd.ms-project', 'application/xml', 'text/xml'):
        result = subprocess.check_output(['gio', 'mime', mime], env=env, text=True)
        assert desktop.name in result, result
    for hook in ('postinst', 'postrm'):
        subprocess.run(['sh', '-n', str(ROOT / 'packaging' / hook)], check=True)
    print('MIME recognition (MPP/MPP uppercase/MPT) and Open With discovery passed.')
if args.deb:
    def archive_members(option):
        data = subprocess.check_output(['dpkg-deb', option, str(args.deb)])
        return tarfile.open(fileobj=io.BytesIO(data), mode='r:')
    with archive_members('--fsys-tarfile') as archive:
        assert archive.extractfile(f'./usr/share/applications/{APP_ID}.desktop').read().decode() == text
        assert archive.extractfile(f'./usr/share/mime/packages/{APP_ID}.xml')
        assert archive.extractfile('./opt/projectviewer/parser/runtime/bin/java')
    with archive_members('--ctrl-tarfile') as archive:
        control = archive.extractfile('./control').read().decode()
        for dependency in ('shared-mime-info', 'desktop-file-utils'):
            assert dependency in control
        for hook in ('postinst', 'postrm'):
            assert archive.getmember(f'./{hook}').mode & 0o111
            assert archive.extractfile(f'./{hook}').read() == (ROOT / 'packaging' / hook).read_bytes()
    print('Debian package contains the MIME definition, desktop entry and executable cache hooks.')
