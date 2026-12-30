#!/usr/bin/env bash
# Package a Release .app built by `flutter build macos --release` into a
# double-clickable .dmg and a .zip for one CPU architecture.
#
# The bundled Java runtime created by scripts/build-mpp-parser.sh is
# architecture specific, so this must run natively on the matching machine
# (Intel runner for x64, Apple Silicon runner for arm64).
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo 'macOS 打包只能在 macOS 上运行。' >&2
  exit 1
fi

VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' pubspec.yaml)"
VERSION="${VERSION%%$'\n'*}"
if [[ -z "$VERSION" ]]; then
  echo 'pubspec.yaml 未提供版本号。' >&2
  exit 1
fi
if [[ -n "${APP_VERSION:-}" && "$APP_VERSION" != "$VERSION" ]]; then
  echo "Tag 版本 $APP_VERSION 与 pubspec 版本 $VERSION 不一致。" >&2
  exit 1
fi

APP="$ROOT/build/macos/Build/Products/Release/ProjectViewer.app"
if [[ ! -d "$APP" ]]; then
  # Xcode may nest products under a configuration name; fall back to a search
  # so the script reports a useful message instead of a bare missing path.
  APP="$(find "$ROOT/build/macos/Build/Products" -maxdepth 2 -type d -name 'ProjectViewer.app' 2>/dev/null || true)"
  APP="${APP%%$'\n'*}"
fi
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo '请先运行 flutter build macos --release。' >&2
  exit 1
fi
PARSER="$ROOT/build/mpp-parser"
if [[ ! -x "$PARSER/runtime/bin/java" ]]; then
  echo '请先运行 scripts/build-mpp-parser.sh，打包需要内置 MPP 解析器。' >&2
  exit 1
fi
MAIN_BINARY="$APP/Contents/MacOS/ProjectViewer"
if [[ ! -x "$MAIN_BINARY" ]]; then
  echo "应用可执行文件不存在：$MAIN_BINARY" >&2
  exit 1
fi

# Name packages after the CPU slice actually produced, not the host, so a
# universal or misconfigured build cannot be published under a wrong arch label.
slices() { lipo -archs "$1" 2>/dev/null | tr ' ' '\n' | awk 'NF' | sort | tr '\n' ' ' | sed 's/ $//'; }
SLICES="$(slices "$MAIN_BINARY")"
case "$SLICES" in
  x86_64) ARCH_NAME='x64'; EXPECTED_SLICE='x86_64' ;;
  arm64) ARCH_NAME='arm64'; EXPECTED_SLICE='arm64' ;;
  *)
    echo "期望单一架构的构建结果，实际为：${SLICES:-未知}。" >&2
    echo '请用 FLUTTER_XCODE_ARCHS=x86_64 或 FLUTTER_XCODE_ARCHS=arm64 分别构建 Intel 与 Apple Silicon 包。' >&2
    exit 1
    ;;
esac
# The parser runtime must match the app slice, otherwise the child JVM cannot run.
JAVA_SLICES="$(slices "$PARSER/runtime/bin/java")"
if [[ "$JAVA_SLICES" != "$EXPECTED_SLICE" ]]; then
  echo "内置 Java 运行时架构为 ${JAVA_SLICES:-未知}，与应用架构 $EXPECTED_SLICE 不一致。" >&2
  exit 1
fi

DIST="$ROOT/dist"
mkdir -p "$DIST"
STAGE="$DIST/ProjectViewer-$VERSION-macos-$ARCH_NAME.app"
rm -rf "$STAGE"
# Copy with ditto so framework symlinks, extended attributes and resource
# forks survive; plain cp -R can break the embedded frameworks.
ditto "$APP" "$STAGE"

# The parser lives in Contents/Resources, not beside the executable: codesign
# treats every subdirectory of Contents/MacOS as a nested bundle and fails with
# "bundle format unrecognized" on data-only folders such as licenses/.
PARSER_DEST="$STAGE/Contents/Resources/parser"
rm -rf "$PARSER_DEST"
ditto "$PARSER" "$PARSER_DEST"
ditto "$ROOT/native/mpp-parser/src" "$PARSER_DEST/source/src"
cp "$ROOT/native/mpp-parser/pom.xml" "$PARSER_DEST/source/pom.xml"
cp "$ROOT/LICENSE" "$STAGE/Contents/Resources/LICENSE.txt"
cp "$ROOT/assets/fonts/LICENSE.txt" "$STAGE/Contents/Resources/FONT-LICENSE.txt"
cp "$ROOT/assets/examples/sample-project.xml" "$STAGE/Contents/Resources/sample-project.xml"

# Adding the parser after Xcode signed the bundle invalidated the signature
# seal. Apple Silicon refuses to launch Mach-O code without a valid signature,
# so the new code is signed before the outer bundle seal is recomputed. Set
# MACOS_SIGN_IDENTITY to a Developer ID for real distribution; without it the
# build is ad-hoc signed and users must allow it via System Settings → Privacy &
# Security → Open Anyway (right-click → Open no longer works since macOS 15).
# Every variable next to a Chinese character must be brace-delimited: macOS
# ships bash 3.2, which is not UTF-8 aware and would absorb the following
# multibyte character into the variable name ("SIGN_IDENTITY）: unbound variable").
SIGN_IDENTITY="${MACOS_SIGN_IDENTITY:--}"
echo "重新签名应用包（${SIGN_IDENTITY}）…"

# Sign only the code this script added: the bundled Java runtime and parser
# native libraries. Flutter's own frameworks and dylibs keep the signatures
# Xcode produced, which avoids stripping entitlements a framework may need.
# Apple recommends signing inside-out rather than relying on --deep.
sign_new_code() {
  local candidate
  while IFS= read -r -d '' candidate; do
    [[ "$(file -b "$candidate" 2>/dev/null)" == *Mach-O* ]] || continue
    # A failed signature must stop the build: an unsigned Mach-O binary in the
    # bundle is rejected by Gatekeeper on launch.
    codesign --force --sign "$SIGN_IDENTITY" "$candidate" ||
      { echo "签名失败：$candidate" >&2; exit 1; }
  done < <(find "$1" -type f -print0)
}
sign_new_code "$PARSER_DEST"
# Recompute the outer bundle seal and give the app its release entitlements.
codesign --force --sign "$SIGN_IDENTITY" \
  --entitlements "$ROOT/macos/Runner/Release.entitlements" "$STAGE"
codesign --verify --deep --strict "$STAGE"

# Prove the packaged runtime and jars work before publishing anything.
SMOKE="$ROOT/build/macos-parser-smoke.json"
rm -f "$SMOKE"
(
  cd "$PARSER_DEST"
  ./runtime/bin/java -Xmx512m -Djava.awt.headless=true \
    -cp "projectviewer-mpp-parser.jar:lib/*" \
    com.projectviewer.parser.MppParser "$ROOT/test/fixtures/mpp/baseline.mpp" "$SMOKE"
)
if [[ ! -s "$SMOKE" ]]; then
  echo '内置解析器冒烟测试失败：未生成解析结果。' >&2
  exit 1
fi

NAME="ProjectViewer-$VERSION-macos-$ARCH_NAME"
ZIP="$DIST/$NAME.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$ZIP"

# Stage the disk image from a folder so the volume shows the app, an
# Applications shortcut for drag-to-install, and a note.
DMG_STAGE="$ROOT/build/dmg-$ARCH_NAME"
rm -rf "$DMG_STAGE"
mkdir -p "$DMG_STAGE"
ditto "$STAGE" "$DMG_STAGE/ProjectViewer.app"
ln -s /Applications "$DMG_STAGE/Applications"
cat > "$DMG_STAGE/README.txt" <<EOF
ProjectViewer ${VERSION} — macOS ${EXPECTED_SLICE} 桌面版

将 ProjectViewer.app 拖到本窗口中的「Applications / 应用程序」快捷方式上即可安装，
不要直接从磁盘映像中启动。

本包使用临时签名，未经过 Apple 公证。
首次打开时会提示「无法验证开发者」或「Apple 无法检查其是否包含恶意软件」：
1. 点击「完成」（不要选择「移到废纸篓」）。
2. 打开「系统设置」→「隐私与安全性」，在「安全性」区域点击「仍要打开」；
   macOS 12 请打开「系统偏好设置」→「安全性与隐私」→「通用」→「仍要打开」。
3. 按提示输入密码并确认，再次点击「打开」。
之后即可从「应用程序」或启动台正常打开。
若提示「已损坏，无法打开」，请在终端执行：
xattr -dr com.apple.quarantine /Applications/ProjectViewer.app
然后再从「应用程序」中打开。

进入软件后点击「查看示例项目」体验甘特图和任务表。
支持直接打开 MPP / MPT 及 XML（MSPDI），MPP 使用内置 MPXJ 和 Java 本地解析。
受密码保护的文件暂不支持；MPX 格式尚未接入。
程序只读，不会修改或上传项目文件。

运行需要 macOS 12 或更新版本，CPU 架构须为 ${EXPECTED_SLICE}。
请保留 ProjectViewer.app 整体，不要只复制其中的可执行文件。
EOF
DMG="$DIST/$NAME.dmg"
rm -f "$DMG"
hdiutil create -volname "ProjectViewer $VERSION" -srcfolder "$DMG_STAGE" \
  -ov -format UDZO "$DMG" >/dev/null
rm -rf "$DMG_STAGE"

(
  cd "$DIST"
  shasum -a 256 "$NAME.zip" "$NAME.dmg" | awk '{print $1"  "$2}' > "SHA256SUMS-macos-$ARCH_NAME.txt"
)

for path in "$STAGE" "$ZIP" "$DMG"; do
  echo "$path"
done
