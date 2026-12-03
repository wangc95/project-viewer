#!/usr/bin/env python3
"""Measure process launch to the native first-frame signal under one Xvfb."""
import argparse
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import time
import threading

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('binary', type=Path)
parser.add_argument('--runs', type=int, default=7)
parser.add_argument('--in-display', action='store_true', help=argparse.SUPPRESS)
args = parser.parse_args()
if args.runs < 1:
    parser.error('--runs must be positive')
if not args.in_display:
    sys.exit(subprocess.call(['xvfb-run', '-a', sys.executable, __file__,
                             str(args.binary.resolve()), '--runs', str(args.runs),
                             '--in-display']))
env = os.environ.copy()
for key in ('LD_LIBRARY_PATH', 'WAYLAND_DISPLAY', 'PKG_CONFIG_PATH'):
    env.pop(key, None)
env.update(GDK_BACKEND='x11', LIBGL_ALWAYS_SOFTWARE='1', PROJECTVIEWER_SMOKE_TEST='1')
samples = []
for _ in range(args.runs):
    start = time.monotonic()
    process = subprocess.Popen([str(args.binary.resolve())], env=env,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                               text=True)
    received = []
    def read_marker():
        for line in process.stdout:
            if line.startswith('PROJECTVIEWER_FIRST_FRAME_RENDERED'):
                received.append((time.monotonic() - start) * 1000)
    reader = threading.Thread(target=read_marker, daemon=True)
    reader.start()
    try:
        process.wait(timeout=30)
        reader.join(timeout=1)
        if process.returncode != 0 or not received:
            raise RuntimeError(f'No first frame, application exit: {process.returncode}')
        samples.append(round(received[0], 1))
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
print(json.dumps({'binary': str(args.binary), 'runs': args.runs,
                  'first_frame_ms': samples, 'median_ms': statistics.median(samples)},
                 indent=2))
