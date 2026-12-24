#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MVN="${MVN_BIN:-mvn}"
# macOS ships BSD readlink without -f, so resolve the Java home via the JDK itself.
if [[ -n "${JAVA_HOME:-}" ]]; then
  JDK="$JAVA_HOME"
elif command -v java >/dev/null 2>&1; then
  JAVA_BIN="$(command -v java)"
  # Follow symlinks by hand; /usr/bin/java is a stub on macOS and JDK layouts differ.
  for _ in 1 2 3 4 5 6 7 8; do
    if [[ -L "$JAVA_BIN" ]]; then
      LINK="$(readlink "$JAVA_BIN")"
      case "$LINK" in
        /*) JAVA_BIN="$LINK" ;;
        *) JAVA_BIN="$(dirname "$JAVA_BIN")/$LINK" ;;
      esac
    else
      break
    fi
  done
  JDK="$(cd -- "$(dirname -- "$JAVA_BIN")/.." && pwd)"
else
  echo '构建 MPP 解析器需要 Maven 和 JDK 21（含 jlink），请设置 JAVA_HOME。' >&2; exit 1
fi
for binary in "$MVN" "$JDK/bin/java" "$JDK/bin/jlink"; do
  if ! command -v "$binary" >/dev/null; then
    echo '构建 MPP 解析器需要 Maven 和 JDK 21（含 jlink）。' >&2; exit 1
  fi
done
"$MVN" -B -f "$ROOT/native/mpp-parser/pom.xml" clean package
TARGET="$ROOT/native/mpp-parser/target"
OUTPUT="$ROOT/build/mpp-parser"
mkdir -p "$OUTPUT/lib" "$OUTPUT/licenses"
find "$OUTPUT" -maxdepth 1 -type f -name "*-mpp-parser.jar" -delete
cp "$TARGET/projectviewer-mpp-parser.jar" "$OUTPUT/"
# Keep MPXJ as a replaceable library, do not statically merge it into the app.
find "$OUTPUT/lib" -name '*.jar' -delete
cp "$TARGET/lib/"*.jar "$OUTPUT/lib/"
cp "$ROOT/native/mpp-parser/LICENSE-MPXJ.txt" "$OUTPUT/licenses/"
# A jlink runtime is CPU-specific, so reuse it only when it matches this host.
# Avoid `| head`/`| grep -q` here: an early reader closes the pipe, and with
# pipefail that SIGPIPE would look like a failed check.
java_arch() {
  "$1" -XshowSettings:properties -version 2>&1 |
    awk -F' = ' '/^ *os\.arch = /{print $2; exit}'
}
runtime_matches_host() {
  local runtime="$OUTPUT/runtime"
  [[ -x "$runtime/bin/java" ]] || return 1
  # jdk.charsets must be present or legacy MPP code pages fail to decode.
  [[ "$("$runtime/bin/java" --list-modules 2>/dev/null)" == *jdk.charsets* ]] || return 1
  local runtime_arch host_arch
  runtime_arch="$(java_arch "$runtime/bin/java")"
  host_arch="$(java_arch "$JDK/bin/java")"
  [[ -n "$runtime_arch" && "$runtime_arch" == "$host_arch" ]]
}
if ! runtime_matches_host; then
  if [[ -d "$OUTPUT/runtime" ]]; then mv "$OUTPUT/runtime" "$ROOT/build/java-runtime.previous.$(date +%s)"; fi
  "$JDK/bin/jlink" --add-modules java.base,java.desktop,java.logging,java.xml,java.sql,java.naming,jdk.unsupported,jdk.charsets \
    --strip-debug --no-header-files --no-man-pages --compress=zip-6 --output "$OUTPUT/runtime"
fi
if [[ ! -f "$OUTPUT/runtime/lib/server/classes.jsa" ]]; then
  "$OUTPUT/runtime/bin/java" -Xshare:dump >/dev/null 2>&1 || true
fi
cp "$JDK/release" "$OUTPUT/licenses/JAVA-release.txt"
python3 "$ROOT/scripts/parser-licenses.py" "$OUTPUT"
# Build a deterministic sorted relative classpath so AppCDS remains valid after relocation.
SORTED_CP="projectviewer-mpp-parser.jar"
while IFS= read -r jar; do
  SORTED_CP="$SORTED_CP:lib/$jar"
done < <(cd "$OUTPUT/lib" && LC_ALL=C ls -1 *.jar)
rm -f "$OUTPUT/mpp-parser.jsa"
if ! (cd "$OUTPUT" && ./runtime/bin/java -Xmx512m -Djava.awt.headless=true \
    -XX:ArchiveClassesAtExit=mpp-parser.jsa \
    -cp "$SORTED_CP" com.projectviewer.parser.MppParser \
    "$ROOT/test/fixtures/mpp/baseline.mpp" "$ROOT/build/mpp-parser-smoke.json"); then
  rm -f "$OUTPUT/mpp-parser.jsa"
  (cd "$OUTPUT" && ./runtime/bin/java -Xmx512m -Djava.awt.headless=true \
    -cp "$SORTED_CP" com.projectviewer.parser.MppParser \
    "$ROOT/test/fixtures/mpp/baseline.mpp" "$ROOT/build/mpp-parser-smoke.json")
fi
echo "本地 MPP 解析器已生成：$OUTPUT"
