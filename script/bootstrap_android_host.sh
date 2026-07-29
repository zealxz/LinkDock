#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-bootstrap}"
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST_ROOT="$PROJECT_ROOT/AndroidHost"
TOOLCHAIN_ROOT="$PROJECT_ROOT/.toolchains"
JDK_ROOT="$TOOLCHAIN_ROOT/jdk-17"
SDK_ROOT="$TOOLCHAIN_ROOT/android-sdk"
GRADLE_ROOT="$TOOLCHAIN_ROOT/gradle-9.4.1"
SDK_MANAGER="$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager"

ANDROID_TOOLS_URL="https://mirrors.cloud.tencent.com/AndroidSDK/commandlinetools-mac_arm64-15859902_latest.zip"
ANDROID_TOOLS_ORIGIN_URL="https://dl.google.com/android/repository/commandlinetools-mac_arm64-15859902_latest.zip"
ANDROID_TOOLS_SHA256="835b62a26162b229b441d1f6d4680383815a270809eb33522c0d480fa5002c4e"
CORRETTO_URL="https://corretto.aws/downloads/latest/amazon-corretto-17-aarch64-macos-jdk.tar.gz"
CORRETTO_SHA_URL="https://corretto.aws/downloads/latest_sha256/amazon-corretto-17-aarch64-macos-jdk.tar.gz"
GRADLE_VERSION="9.4.1"
GRADLE_URL="https://mirrors.cloud.tencent.com/gradle/gradle-${GRADLE_VERSION}-bin.zip"
GRADLE_ORIGIN_URL="https://services.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip"
GRADLE_SHA_URL="${GRADLE_ORIGIN_URL}.sha256"
GRADLE_SHA_FALLBACK_URL="https://downloads.gradle.org/distributions/gradle-${GRADLE_VERSION}-bin.zip.sha256"
TEMP_JDK_DIR=""
TEMP_SDK_DIR=""
TEMP_GRADLE_DIR=""
TEMP_PROXY_DIR=""
SDK_PROXY_PID=""

cleanup() {
  if [[ -n "$SDK_PROXY_PID" ]]; then
    kill -TERM "$SDK_PROXY_PID" >/dev/null 2>&1 || true
  fi
  for temp_dir in "$TEMP_JDK_DIR" "$TEMP_SDK_DIR" "$TEMP_GRADLE_DIR" "$TEMP_PROXY_DIR"; do
    case "$temp_dir" in
      /tmp/remote-phone-*) rm -rf -- "$temp_dir" ;;
    esac
  done
}
trap cleanup EXIT

start_sdk_mirror_proxy() {
  TEMP_PROXY_DIR="$(mktemp -d /tmp/remote-phone-sdk-proxy.XXXXXX)"
  PROXY_PORT_FILE="$TEMP_PROXY_DIR/port"
  PROXY_LOG_FILE="$TEMP_PROXY_DIR/proxy.log"
  python3 "$PROJECT_ROOT/script/android_sdk_mirror_proxy.py" \
    --port-file "$PROXY_PORT_FILE" \
    >"$PROXY_LOG_FILE" 2>&1 &
  SDK_PROXY_PID=$!

  for _ in {1..50}; do
    [[ -s "$PROXY_PORT_FILE" ]] && break
    kill -0 "$SDK_PROXY_PID" >/dev/null 2>&1 || break
    sleep 0.1
  done
  if [[ ! -s "$PROXY_PORT_FILE" ]]; then
    echo "Android SDK 镜像桥接启动失败：" >&2
    sed -n '1,80p' "$PROXY_LOG_FILE" >&2 || true
    exit 1
  fi
  SDK_PROXY_PORT="$(sed -n '1p' "$PROXY_PORT_FILE")"
  export SDK_TEST_BASE_URL="http://127.0.0.1:${SDK_PROXY_PORT}/"
}

check_status() {
  [[ -x "$JDK_ROOT/bin/java" ]] && echo "JDK 17：已准备" || echo "JDK 17：未准备"
  [[ -x "$SDK_MANAGER" ]] && echo "Android SDK 管理器：已准备" || echo "Android SDK 管理器：未准备"
  [[ -x "$GRADLE_ROOT/bin/gradle" ]] && echo "Gradle ${GRADLE_VERSION}：已准备" || echo "Gradle ${GRADLE_VERSION}：未准备"
  [[ -f "$HOST_ROOT/gradlew" ]] && echo "Gradle Wrapper：已生成" || echo "Gradle Wrapper：未生成"
}

if [[ "$MODE" == "--check" || "$MODE" == "check" ]]; then
  check_status
  exit 0
fi

mkdir -p "$TOOLCHAIN_ROOT"

if [[ ! -x "$JDK_ROOT/bin/java" ]]; then
  TEMP_JDK_DIR="$(mktemp -d /tmp/remote-phone-jdk.XXXXXX)"
  JDK_ARCHIVE="$TEMP_JDK_DIR/jdk.tar.gz"
  JDK_SHA256="$(curl --fail --location --silent --show-error "$CORRETTO_SHA_URL")"
  curl --fail --location --show-error "$CORRETTO_URL" -o "$JDK_ARCHIVE"
  echo "$JDK_SHA256  $JDK_ARCHIVE" | shasum -a 256 -c -
  tar -xzf "$JDK_ARCHIVE" -C "$TEMP_JDK_DIR"
  JDK_HOME_SOURCE="$(find "$TEMP_JDK_DIR" -type d -path '*/Contents/Home' -print -quit)"
  if [[ -z "$JDK_HOME_SOURCE" ]]; then
    echo "JDK 归档中没有 Contents/Home" >&2
    exit 1
  fi
  mkdir -p "$JDK_ROOT"
  /usr/bin/ditto "$JDK_HOME_SOURCE" "$JDK_ROOT"
fi

export JAVA_HOME="$JDK_ROOT"
export PATH="$JAVA_HOME/bin:$PATH"

if [[ ! -x "$SDK_MANAGER" ]]; then
  TEMP_SDK_DIR="$(mktemp -d /tmp/remote-phone-sdk.XXXXXX)"
  SDK_ARCHIVE="$TEMP_SDK_DIR/command-line-tools.zip"
  echo "Google 官方下载在当前网络不可达，使用腾讯云镜像并按官方 SHA-256 校验："
  echo "  $ANDROID_TOOLS_ORIGIN_URL"
  curl --fail --location --show-error "$ANDROID_TOOLS_URL" -o "$SDK_ARCHIVE"
  echo "$ANDROID_TOOLS_SHA256  $SDK_ARCHIVE" | shasum -a 256 -c -
  unzip -q "$SDK_ARCHIVE" -d "$TEMP_SDK_DIR/unpacked"
  mkdir -p "$SDK_ROOT/cmdline-tools"
  /usr/bin/ditto "$TEMP_SDK_DIR/unpacked/cmdline-tools" "$SDK_ROOT/cmdline-tools/latest"
fi

export ANDROID_HOME="$SDK_ROOT"
export ANDROID_SDK_ROOT="$SDK_ROOT"
export PATH="$SDK_ROOT/platform-tools:$SDK_ROOT/cmdline-tools/latest/bin:$PATH"

if [[ ! -x "$GRADLE_ROOT/bin/gradle" ]]; then
  TEMP_GRADLE_DIR="$(mktemp -d /tmp/remote-phone-gradle.XXXXXX)"
  GRADLE_ARCHIVE="$TEMP_GRADLE_DIR/gradle.zip"
  GRADLE_EXPECTED_SHA="$(curl --fail --location --silent --show-error "$GRADLE_SHA_URL" || true)"
  if [[ -z "$GRADLE_EXPECTED_SHA" ]]; then
    GRADLE_EXPECTED_SHA="$(curl --fail --location --silent --show-error "$GRADLE_SHA_FALLBACK_URL")"
  fi
  echo "使用腾讯云 Gradle 镜像并按官方 SHA-256 校验："
  echo "  $GRADLE_ORIGIN_URL"
  curl --fail --location --show-error "$GRADLE_URL" -o "$GRADLE_ARCHIVE"
  echo "$GRADLE_EXPECTED_SHA  $GRADLE_ARCHIVE" | shasum -a 256 -c -
  unzip -q "$GRADLE_ARCHIVE" -d "$TOOLCHAIN_ROOT"
fi

if [[ ! -t 0 ]]; then
  echo
  echo "基础工具已准备。Android SDK 许可必须由你本人阅读并接受。"
  echo "请在终端运行："
  echo "  $PROJECT_ROOT/script/bootstrap_android_host.sh"
  exit 3
fi

echo
echo "下一步会显示 Google Android SDK 许可条款。请阅读后自行决定是否输入 y。"
start_sdk_mirror_proxy
"$SDK_MANAGER" --sdk_root="$SDK_ROOT" --licenses
"$SDK_MANAGER" --sdk_root="$SDK_ROOT" \
  "platforms;android-36" \
  "build-tools;36.0.0" \
  "platform-tools"

printf 'sdk.dir=%s\n' "$SDK_ROOT" > "$HOST_ROOT/local.properties"
"$GRADLE_ROOT/bin/gradle" -p "$HOST_ROOT" wrapper \
  --gradle-version "$GRADLE_VERSION" \
  --distribution-type bin
"$HOST_ROOT/gradlew" -p "$HOST_ROOT" :app:testDebugUnitTest :app:assembleDebug

echo "Android Host APK：$HOST_ROOT/app/build/outputs/apk/debug/app-debug.apk"
