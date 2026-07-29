#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JDK_ROOT="$PROJECT_ROOT/.toolchains/jdk-17"
STUB_ROOT="$PROJECT_ROOT/.toolchains/android-api-stub-33"
STUB_JAR="$STUB_ROOT/android-all.jar"
OUTPUT_ROOT="$PROJECT_ROOT/.build/android-host-compile-smoke-test"
STUB_URL="https://maven.aliyun.com/repository/central/org/robolectric/android-all/13-robolectric-9030017/android-all-13-robolectric-9030017.jar"
STUB_SHA_URL="https://repo1.maven.org/maven2/org/robolectric/android-all/13-robolectric-9030017/android-all-13-robolectric-9030017.jar.sha256"

if [[ ! -x "$JDK_ROOT/bin/javac" ]]; then
  echo "缺少项目内 JDK 17；请先运行 bootstrap_android_host.sh" >&2
  exit 1
fi

if [[ ! -f "$STUB_JAR" ]]; then
  TEMP_STUB_DIR="$(mktemp -d /tmp/remote-phone-android-stub.XXXXXX)"
  trap 'rm -rf "$TEMP_STUB_DIR"' EXIT
  STUB_ARCHIVE="$TEMP_STUB_DIR/android-all.jar"
  STUB_SHA256="$(curl --fail --location --silent --show-error "$STUB_SHA_URL")"
  curl --fail --location --show-error "$STUB_URL" -o "$STUB_ARCHIVE"
  echo "$STUB_SHA256  $STUB_ARCHIVE" | shasum -a 256 -c -
  mkdir -p "$STUB_ROOT"
  install -m 644 "$STUB_ARCHIVE" "$STUB_JAR"
fi

rm -rf "$OUTPUT_ROOT"
mkdir -p "$OUTPUT_ROOT"
HOST_SOURCES=()
while IFS= read -r source; do
  HOST_SOURCES+=("$source")
done < <(find \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java" \
  -name '*.java' -print | sort)
"$JDK_ROOT/bin/javac" \
  -Xlint:all,-classfile,-deprecation \
  -Werror \
  -cp "$STUB_JAR" \
  -d "$OUTPUT_ROOT" \
  "${HOST_SOURCES[@]}" \
  "$PROJECT_ROOT/AndroidHost/tools/R.java"

echo "Android Host Java 编译冒烟测试通过：${#HOST_SOURCES[@]} 个源文件"
