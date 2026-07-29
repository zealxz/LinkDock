#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="RemotePhoneLink"
DISPLAY_NAME="LinkDock"
BUNDLE_ID="com.local.remotephonelink"
MIN_SYSTEM_VERSION="14.0"
BUILD_CONFIGURATION="${REMOTE_PHONE_BUILD_CONFIGURATION:-debug}"
BUILD_NUMBER="${REMOTE_PHONE_BUILD_NUMBER:-$(date -u +%Y%m%d%H%M%S)}"
SIGNING_IDENTITY="${REMOTE_PHONE_CODESIGN_IDENTITY:-}"
PREBUILT_BINARY="${REMOTE_PHONE_PREBUILT_BINARY:-}"

if [[ "$MODE" == "--package" || "$MODE" == "package" ]]; then
  BUILD_CONFIGURATION="${REMOTE_PHONE_BUILD_CONFIGURATION:-release}"
fi

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$PROJECT_ROOT/dist"

# 版本号单一事实源：Sources/RemotePhoneLink/Support/AppVersion.swift。
# 这里提取后写入 Info.plist，避免脚本与代码内回退值各自漂移。
APP_VERSION="$(/usr/bin/sed -nE 's/.*static let current = "([^"]+)".*/\1/p' \
  "$PROJECT_ROOT/Sources/RemotePhoneLink/Support/AppVersion.swift" | /usr/bin/head -n 1)"
if [[ -z "$APP_VERSION" ]]; then
  echo "无法从 AppVersion.swift 提取版本号" >&2
  exit 1
fi
APP_BUNDLE="$DIST_DIR/$DISPLAY_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

cd "$PROJECT_ROOT"
if [[ "${REMOTE_PHONE_KEEP_SESSION:-0}" != "1" ]]; then
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true

  # A forced rebuild may terminate the UI before its application delegate can
  # stop the private ADB server. Clean only this app's isolated server port.
  ADB_EXECUTABLE="$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/Tools/platform-tools/adb"
  if [[ -x "$ADB_EXECUTABLE" ]]; then
    ADB_SERVER_SOCKET="tcp:localhost:5038" \
      ANDROID_ADB_SERVER_PORT="5038" \
      "$ADB_EXECUTABLE" kill-server >/dev/null 2>&1 || true
  fi
fi

if [[ "${REMOTE_PHONE_SKIP_TOOL_BOOTSTRAP:-0}" != "1" ]] && \
   ! "$PROJECT_ROOT/script/bootstrap_tools.sh"; then
  echo "警告：运行组件下载失败；应用仍会构建，但投屏前需重新运行 bootstrap_tools.sh。" >&2
fi

# Keep the official Mach-O files out of the signed app bundle.  macOS may
# alter their execution context when they are nested under Resources; the app
# verifies this archive and extracts it to Application Support on first run.
TOOLS_SOURCE_DIR="$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/Tools"
RUNTIME_ARCHIVE="$PROJECT_ROOT/.build/ToolsRuntime.zip"
RUNTIME_CHECKSUM="$PROJECT_ROOT/.build/ToolsRuntime.sha256"
RUNTIME_FILE_CHECKSUMS="$PROJECT_ROOT/.build/ToolsRuntime.files.sha256"
rm -f "$RUNTIME_ARCHIVE" "$RUNTIME_CHECKSUM" "$RUNTIME_FILE_CHECKSUMS"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$TOOLS_SOURCE_DIR" "$RUNTIME_ARCHIVE"
/usr/bin/shasum -a 256 "$RUNTIME_ARCHIVE" | /usr/bin/awk '{print $1}' > "$RUNTIME_CHECKSUM"
(
  cd "$TOOLS_SOURCE_DIR"
  /usr/bin/find . -type f -print | LC_ALL=C /usr/bin/sort | while IFS= read -r relative_path; do
    /usr/bin/shasum -a 256 "$relative_path" | /usr/bin/sed 's#  \./#  #'
  done
) > "$RUNTIME_FILE_CHECKSUMS"

if [[ -n "$PREBUILT_BINARY" ]]; then
  if [[ ! -x "$PREBUILT_BINARY" ]]; then
    echo "指定的预构建主程序不可执行：$PREBUILT_BINARY" >&2
    exit 1
  fi
  BUILD_BINARY="$PREBUILT_BINARY"
else
  swift build -c "$BUILD_CONFIGURATION" --jobs 1
  BUILD_DIR="$(swift build -c "$BUILD_CONFIGURATION" --show-bin-path)"
  BUILD_BINARY="$BUILD_DIR/$APP_NAME"
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

cp "$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/ToolManifest.json" "$APP_RESOURCES/"
cp "$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/ThirdPartyNotices.txt" "$APP_RESOURCES/"
cp "$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/AppIcon.icns" "$APP_RESOURCES/"
cp "$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/AppIcon.png" "$APP_RESOURCES/"
cp "$RUNTIME_ARCHIVE" "$APP_RESOURCES/ToolsRuntime.zip"
cp "$RUNTIME_CHECKSUM" "$APP_RESOURCES/ToolsRuntime.sha256"
cp "$RUNTIME_FILE_CHECKSUMS" "$APP_RESOURCES/ToolsRuntime.files.sha256"

# The Android Host is deliberately kept as a regular resource rather than a
# nested executable. The Mac app exposes it only through a ten-minute,
# random-path local download QR code for a phone on the same LAN.
HOST_APK="$PROJECT_ROOT/AndroidHost/app/build/outputs/apk/debug/app-debug.apk"
if [[ -f "$HOST_APK" ]]; then
  cp "$HOST_APK" "$APP_RESOURCES/RemotePhoneHost.apk"
  HOST_VERSION="$(/usr/bin/sed -nE 's/^[[:space:]]*versionName = "([^"]+)".*/\1/p' \
    "$PROJECT_ROOT/AndroidHost/app/build.gradle.kts" | /usr/bin/head -n 1)"
  if [[ -n "$HOST_VERSION" ]]; then
    cp "$HOST_APK" "$DIST_DIR/$DISPLAY_NAME-手机端-$HOST_VERSION.apk"
  fi
else
  echo "提示：未找到 Android Host APK；本次桌面包不含扫码安装入口。" >&2
fi

cat > "$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

# Swift already emits an Apple Silicon linker-signed executable. macOS 26 on
# this machine allows that executable when started as a local developer build,
# but LaunchServices requires a real Apple signing identity for a `.app`.
# Never replace it with `codesign -s -`: the resulting ad-hoc app is killed by
# Apple System Policy. Supply an Apple Development or Developer ID identity
# explicitly when one is available.
if [[ -n "$SIGNING_IDENTITY" ]]; then
  codesign --force --options runtime --timestamp=none --sign "$SIGNING_IDENTITY" "$APP_BINARY"
  codesign --force --options runtime --timestamp=none --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
else
  codesign --verify --strict "$BUILD_BINARY"
  echo "提示：未配置 Apple 代码签名身份；Run 将启动本地构建，.app 仅作为待签名包。" >&2
fi

open_app() {
  if [[ -n "$SIGNING_IDENTITY" ]]; then
    /usr/bin/open -n "$APP_BUNDLE"
  else
    REMOTE_PHONE_BUNDLE_RESOURCES_DIR="$APP_RESOURCES" \
      "$BUILD_BINARY" >/dev/null 2>&1 &
  fi
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 2
    pgrep -x "$APP_NAME" >/dev/null
    if [[ -n "$SIGNING_IDENTITY" ]]; then
      codesign --verify --deep --strict "$APP_BUNDLE"
    else
      codesign --verify --strict "$BUILD_BINARY"
    fi
    ;;
  --package|package)
    if [[ -n "$SIGNING_IDENTITY" ]]; then
      codesign --verify --deep --strict "$APP_BUNDLE"
    else
      codesign --verify --strict "$BUILD_BINARY"
    fi
    echo "$APP_BUNDLE"
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--package]" >&2
    exit 2
    ;;
esac
