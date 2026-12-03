#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
FLUTTER="${FLUTTER_BIN:-flutter}"
LOCAL_TOOLCHAIN="${PROJECTVIEWER_TOOLCHAIN:-${PROJECTLENS_TOOLCHAIN:-$HOME/.cache/projectviewer-linux-toolchain}}"
if [[ ! -d "$LOCAL_TOOLCHAIN" && -d "$HOME/.cache/projectlens-linux-toolchain" ]]; then
  LOCAL_TOOLCHAIN="$HOME/.cache/projectlens-linux-toolchain"
fi
if [[ -x "$LOCAL_TOOLCHAIN/bin/clang++" && -x "$LOCAL_TOOLCHAIN/bin/pkg-config" ]]; then
  export PATH="$LOCAL_TOOLCHAIN/bin:$PATH"
  export LD_LIBRARY_PATH="$LOCAL_TOOLCHAIN/root/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
if ! command -v "$FLUTTER" >/dev/null 2>&1; then
  if [[ -x "$HOME/.cache/projectviewer-flutter/bin/flutter" ]]; then
    FLUTTER="$HOME/.cache/projectviewer-flutter/bin/flutter"
  elif [[ -x "$HOME/.cache/projectlens-flutter/bin/flutter" ]]; then
    FLUTTER="$HOME/.cache/projectlens-flutter/bin/flutter"
  else
    echo 'Flutter SDK 未找到。请设置 FLUTTER_BIN 或将 flutter 加入 PATH。' >&2
    exit 1
  fi
fi
for tool in clang++ cmake ninja pkg-config; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "缺少构建工具：$tool。请安装 clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev。" >&2
    exit 1
  fi
done
"$ROOT/scripts/build-mpp-parser.sh"
"$FLUTTER" pub get
"$FLUTTER" build linux --release
python3 "$ROOT/scripts/package-linux.py"
