#!/usr/bin/env python3
"""Verify native window resize, normal close and persisted geometry in isolation."""
import argparse
import configparser
import ctypes
import ctypes.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('binary', type=Path)
parser.add_argument('--in-session', action='store_true', help=argparse.SUPPRESS)
args = parser.parse_args()
binary = args.binary.resolve()
if not args.in_session:
    with tempfile.TemporaryDirectory(prefix='projectviewer-geometry-') as temp:
        env = os.environ.copy()
        for key in ('WAYLAND_DISPLAY', 'LD_LIBRARY_PATH', 'PROJECTVIEWER_SMOKE_TEST'):
            env.pop(key, None)
        for key, folder in (('XDG_CONFIG_HOME', 'config'), ('XDG_DATA_HOME', 'data'),
                            ('XDG_CACHE_HOME', 'cache'), ('XDG_RUNTIME_DIR', 'runtime')):
            directory = Path(temp) / folder
            directory.mkdir(mode=0o700)
            env[key] = str(directory)
        env.update(GDK_BACKEND='x11', LIBGL_ALWAYS_SOFTWARE='1',
                   GIO_USE_VFS='local', NO_AT_BRIDGE='1', XDG_CURRENT_DESKTOP='X-Generic')
        sys.exit(subprocess.call([
            'xvfb-run', '-a', '-s', '-screen 0 1600x1000x24', 'dbus-run-session', '--',
            sys.executable, '-I', __file__, str(binary), '--in-session',
        ], env=env))

config = Path(os.environ['XDG_CONFIG_HOME']) / 'projectviewer/window.ini'


def run(*command):
    return subprocess.check_output(command, text=True, timeout=10).strip()


def dimensions(window):
    values = dict(line.split('=', 1) for line in
                  run('xdotool', 'getwindowgeometry', '--shell', window).splitlines())
    return int(values['WIDTH']), int(values['HEIGHT'])


def request_close(window):
    class ClientMessage(ctypes.Structure):
        _fields_ = [('type', ctypes.c_int), ('serial', ctypes.c_ulong),
                    ('send_event', ctypes.c_int), ('display', ctypes.c_void_p),
                    ('window', ctypes.c_ulong), ('message_type', ctypes.c_ulong),
                    ('format', ctypes.c_int), ('data', ctypes.c_long * 5)]

    class Event(ctypes.Union):
        _fields_ = [('client', ClientMessage), ('padding', ctypes.c_long * 24)]

    x11 = ctypes.CDLL(ctypes.util.find_library('X11'))
    x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x11.XOpenDisplay.restype = ctypes.c_void_p
    x11.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    x11.XInternAtom.restype = ctypes.c_ulong
    x11.XSendEvent.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int,
                              ctypes.c_long, ctypes.POINTER(Event)]
    x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
    display = x11.XOpenDisplay(None)
    assert display, 'Cannot connect to isolated X display'
    try:
        event = Event()
        event.client.type = 33  # ClientMessage
        event.client.display = display
        event.client.window = int(window)
        event.client.message_type = x11.XInternAtom(display, b'WM_PROTOCOLS', 0)
        event.client.format = 32
        event.client.data[0] = x11.XInternAtom(display, b'WM_DELETE_WINDOW', 0)
        assert x11.XSendEvent(display, int(window), 0, 0, ctypes.byref(event))
    finally:
        x11.XCloseDisplay(display)


def saved_dimensions():
    settings = configparser.ConfigParser()
    settings.read(config)
    return settings.getint('Window', 'width'), settings.getint('Window', 'height')


def write_dimensions(width, height):
    config.parent.mkdir(parents=True, exist_ok=True)
    config.write_text(f'[Window]\nwidth={width}\nheight={height}\n')


def wait_dimensions(window, expected):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        actual = dimensions(window)
        if actual == expected:
            # Let GTK allocate the Flutter surface before clicking its header.
            time.sleep(0.3)
            return
        time.sleep(0.05)
    raise AssertionError(f'Expected window {expected}, got {actual}')


def check(label, expected, resize=None, close_protocol=False):
    with tempfile.TemporaryFile(mode='w+') as log:
        process = subprocess.Popen([str(binary)], cwd=ROOT,
                                   stdout=log, stderr=subprocess.STDOUT)
        try:
            window = run('xdotool', 'search', '--sync', '--onlyvisible',
                         '--name', '^ProjectViewer$').splitlines()[0]
            wait_dimensions(window, expected)
            if resize:
                run('xdotool', 'windowsize', '--sync', window,
                    str(resize[0]), str(resize[1]))
                wait_dimensions(window, resize)
            if close_protocol:
                # Send the same WM_DELETE_WINDOW request as a WM's Alt+F4.
                request_close(window)
            else:
                width, _ = dimensions(window)
                run('xdotool', 'mousemove', '--window', window,
                    str(width - 55), '32', 'click', '1')
            process.wait(timeout=10)
            assert process.returncode == 0, f'Exit status: {process.returncode}'
            assert config.is_file(), 'Normal close did not create window.ini'
            saved = saved_dimensions()
            wanted = resize or expected
            assert saved == wanted, f'Expected saved size {wanted}, got {saved}'
            print(f'{label}: window={expected}, saved={saved} PASS', flush=True)
        except Exception:
            log.seek(0)
            print(log.read(), file=sys.stderr)
            raise
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


check('Default, resize and header close', (1200, 760), resize=(1000, 700))
check('Relaunch restores saved size', (1000, 700), resize=(960, 640))
check('Second relaunch restores latest size', (960, 640))
check('WM close saves the current size', (960, 640), resize=(1040, 680),
      close_protocol=True)
write_dimensions('invalid', 700)
check('Invalid config uses default', (1200, 760))
write_dimensions(30000, 20000)
check('Oversized config fits screen', (1600, 1000))
print('Linux native window geometry tests passed.')
