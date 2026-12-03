#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BINARY="${1:-$ROOT/build/linux/x64/release/bundle/projectviewer}"
if ! command -v xvfb-run >/dev/null; then
  echo '启动测试需要 xvfb-run（Ubuntu 软件包 xvfb）。' >&2
  exit 1
fi
if [[ ! -x "$BINARY" ]]; then
  echo "桌面可执行文件不存在：$BINARY" >&2
  exit 1
fi
mkdir -p "$ROOT/build/linux"
LOG="$ROOT/build/linux/desktop-smoke.log"
env -u LD_LIBRARY_PATH -u WAYLAND_DISPLAY -u PKG_CONFIG_PATH \
  GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 PROJECTVIEWER_SMOKE_TEST=1 \
  timeout 30s xvfb-run -a -s '-screen 0 1440x1018x24' "$BINARY" >"$LOG" 2>&1
cat "$LOG"
grep -q 'PROJECTVIEWER_FIRST_FRAME_RENDERED' "$LOG"
echo 'Linux 桌面首帧渲染测试通过。'
