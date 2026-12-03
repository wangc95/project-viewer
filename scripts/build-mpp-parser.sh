#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MVN="${MVN_BIN:-mvn}"
JDK="${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v java)")")")}"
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
if [[ ! -x "$OUTPUT/runtime/bin/java" ]] || ! "$OUTPUT/runtime/bin/java" --list-modules | grep -q 'jdk.charsets'; then
  if [[ -d "$OUTPUT/runtime" ]]; then mv "$OUTPUT/runtime" "$ROOT/build/java-runtime.previous.$(date +%s)"; fi
  "$JDK/bin/jlink" --add-modules java.base,java.desktop,java.logging,java.xml,java.sql,java.naming,jdk.unsupported,jdk.charsets \
    --strip-debug --no-header-files --no-man-pages --compress=zip-6 --output "$OUTPUT/runtime"
fi
cp "$JDK/release" "$OUTPUT/licenses/JAVA-release.txt"
python3 "$ROOT/scripts/parser-licenses.py" "$OUTPUT"
"$OUTPUT/runtime/bin/java" -Xmx512m -Djava.awt.headless=true -cp "$OUTPUT/projectviewer-mpp-parser.jar:$OUTPUT/lib/*"   com.projectviewer.parser.MppParser "$ROOT/test/fixtures/mpp/baseline.mpp" "$ROOT/build/mpp-parser-smoke.json"
echo "本地 MPP 解析器已生成：$OUTPUT"
