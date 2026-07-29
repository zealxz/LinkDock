#!/usr/bin/env bash
set -euo pipefail

APP_NAME="RemotePhoneLink"
DISPLAY_NAME="LinkDock"
LEGACY_DISPLAY_NAME="远程手机连接"
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUPPORT_ROOT="$HOME/Library/Application Support/$LEGACY_DISPLAY_NAME"
SUPPORT_APP_DIR="$SUPPORT_ROOT/App"
SUPPORT_APP_BUNDLE="$SUPPORT_APP_DIR/$DISPLAY_NAME.app"
LEGACY_SUPPORT_APP_BUNDLE="$SUPPORT_APP_DIR/$LEGACY_DISPLAY_NAME.app"
SUPPORT_LAUNCHER_DIR="$SUPPORT_ROOT/Launcher"
BACKUP_ROOT="$SUPPORT_ROOT/Backups"
BACKUP_APP_DIR="$BACKUP_ROOT/App"
BACKUP_LAUNCHER_DIR="$BACKUP_ROOT/Launchers"
INSTALLED_APP="/Applications/$DISPLAY_NAME.app"
DESKTOP_APP="$HOME/Desktop/$DISPLAY_NAME.app"
LEGACY_INSTALLED_APP="/Applications/$LEGACY_DISPLAY_NAME.app"
LEGACY_DESKTOP_APP="$HOME/Desktop/$LEGACY_DISPLAY_NAME.app"
DESKTOP_COMMAND="$HOME/Desktop/启动LinkDock.command"
DESKTOP_LAUNCHER_APP="$HOME/Desktop/启动 LinkDock.app"
LEGACY_DESKTOP_COMMAND="$HOME/Desktop/启动远程手机连接.command"
PACKAGE_APP="$PROJECT_ROOT/dist/$DISPLAY_NAME.app"
BUILD_STAMP="$(date -u +%Y%m%d-%H%M%S)"
SIGNING_IDENTITY="${REMOTE_PHONE_CODESIGN_IDENTITY:-}"
RUNNING_APP_PIDS=()

collect_running_pids() {
  local expected_command="$1"
  while IFS= read -r candidate_pid; do
    [[ -z "$candidate_pid" ]] && continue
    RUNNING_APP_PIDS+=("$candidate_pid")
  done < <(
    /bin/ps -ax -o pid= -o command= | /usr/bin/awk -v expected="$expected_command" '
      {
        pid = $1
        sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", $0)
        if (index($0, expected) == 1) {
          print pid
        }
      }
    '
  )
}

collect_running_pids "$SUPPORT_APP_BUNDLE/Contents/MacOS/$APP_NAME --start"
collect_running_pids "$LEGACY_SUPPORT_APP_BUNDLE/Contents/MacOS/$APP_NAME --start"
collect_running_pids "$SUPPORT_APP_DIR/$APP_NAME --start"

# Do this before replacing the bundle. Otherwise an old bare build can retain
# its scrcpy child while the new app starts a second session for the same phone.
if (( ${#RUNNING_APP_PIDS[@]} > 0 )); then
  for running_pid in "${RUNNING_APP_PIDS[@]}"; do
    /bin/kill -TERM "$running_pid" >/dev/null 2>&1 || true
  done
  for _ in {1..15}; do
    still_running=0
    for running_pid in "${RUNNING_APP_PIDS[@]}"; do
      /bin/kill -0 "$running_pid" >/dev/null 2>&1 && still_running=1
    done
    [[ "$still_running" == "0" ]] && break
    /bin/sleep 0.1
  done
fi

REMOTE_PHONE_SKIP_TOOL_BOOTSTRAP="${REMOTE_PHONE_SKIP_TOOL_BOOTSTRAP:-0}" \
REMOTE_PHONE_KEEP_SESSION=1 \
  bash "$PROJECT_ROOT/script/build_and_run.sh" --package

if [[ -n "${REMOTE_PHONE_PREBUILT_BINARY:-}" ]]; then
  BUILD_BINARY="$REMOTE_PHONE_PREBUILT_BINARY"
else
  BUILD_DIR="$(swift build -c release --show-bin-path --package-path "$PROJECT_ROOT")"
  BUILD_BINARY="$BUILD_DIR/$APP_NAME"
fi
if [[ ! -x "$BUILD_BINARY" ]]; then
  echo "未找到 Release 可执行文件：$BUILD_BINARY" >&2
  exit 1
fi

# Keep rollback copies out of Finder-facing locations. The user should see one
# current launcher on the Desktop, while previous builds remain recoverable
# under Application Support if a manual rollback is ever needed.
mkdir -p \
  "$SUPPORT_APP_DIR" \
  "$SUPPORT_LAUNCHER_DIR" \
  "$BACKUP_APP_DIR" \
  "$BACKUP_LAUNCHER_DIR"
if [[ -f "$SUPPORT_APP_DIR/$APP_NAME" ]]; then
  mv \
    "$SUPPORT_APP_DIR/$APP_NAME" \
    "$BACKUP_APP_DIR/Legacy-$APP_NAME-$BUILD_STAMP"
fi
if [[ -e "$SUPPORT_APP_BUNDLE" ]]; then
  mv \
    "$SUPPORT_APP_BUNDLE" \
    "$BACKUP_APP_DIR/$DISPLAY_NAME-$BUILD_STAMP.app"
fi
if [[ -e "$LEGACY_SUPPORT_APP_BUNDLE" ]]; then
  mv \
    "$LEGACY_SUPPORT_APP_BUNDLE" \
    "$BACKUP_APP_DIR/$LEGACY_DISPLAY_NAME-$BUILD_STAMP.app"
fi
# Run the executable from a real bundle even when the Finder-facing launcher
# is the local .command fallback. SwiftUI needs Bundle.main's Info.plist and
# resources to create its management window; a bare copied Mach-O does not
# supply that context on this macOS version.
/usr/bin/ditto "$PACKAGE_APP" "$SUPPORT_APP_BUNDLE"
test -x "$SUPPORT_APP_BUNDLE/Contents/MacOS/$APP_NAME"
install -m 755 \
  "$PROJECT_ROOT/script/local_launcher/launch.sh" \
  "$SUPPORT_LAUNCHER_DIR/launch.sh"

# A branded upgrade should not leave the old Finder-facing name beside the
# new one. Preserve any legacy launchers in the rollback directory instead of
# deleting them.
if [[ -e "$LEGACY_INSTALLED_APP" ]]; then
  mv \
    "$LEGACY_INSTALLED_APP" \
    "$BACKUP_LAUNCHER_DIR/Applications-$LEGACY_DISPLAY_NAME-$BUILD_STAMP.app"
fi
if [[ -e "$LEGACY_DESKTOP_APP" ]]; then
  mv \
    "$LEGACY_DESKTOP_APP" \
    "$BACKUP_LAUNCHER_DIR/Desktop-$LEGACY_DISPLAY_NAME-$BUILD_STAMP.app"
fi

# An unsigned .app is rejected by this Mac's current System Policy when Finder
# launches it. Do not ask the user to weaken Gatekeeper just to use a local
# companion app: without a real signing identity, install a reliable desktop
# .command launcher instead. Finder runs it through the system-signed Terminal
# app and it starts the already-verified SwiftUI binary above. When a real
# signing identity is supplied later, install the normal native .app too.
if [[ -n "$SIGNING_IDENTITY" ]]; then
  if [[ -e "$INSTALLED_APP" ]]; then
    mv \
      "$INSTALLED_APP" \
      "$BACKUP_LAUNCHER_DIR/Applications-$DISPLAY_NAME-$BUILD_STAMP.app"
  fi
  /usr/bin/ditto "$PACKAGE_APP" "$INSTALLED_APP"

  if [[ -e "$DESKTOP_APP" ]]; then
    mv \
      "$DESKTOP_APP" \
      "$BACKUP_LAUNCHER_DIR/Desktop-$DISPLAY_NAME-$BUILD_STAMP.app"
  fi
  /usr/bin/ditto "$INSTALLED_APP" "$DESKTOP_APP"
  test -x "$INSTALLED_APP/Contents/MacOS/$APP_NAME"
  test -x "$DESKTOP_APP/Contents/MacOS/$APP_NAME"
else
  if [[ -e "$INSTALLED_APP" ]]; then
    mv \
      "$INSTALLED_APP" \
      "$BACKUP_LAUNCHER_DIR/Applications-$DISPLAY_NAME-$BUILD_STAMP.app"
  fi
  if [[ -e "$DESKTOP_APP" ]]; then
    mv \
      "$DESKTOP_APP" \
      "$BACKUP_LAUNCHER_DIR/Desktop-$DISPLAY_NAME-$BUILD_STAMP.app"
  fi
fi

if [[ -e "$DESKTOP_COMMAND" ]]; then
  mv \
    "$DESKTOP_COMMAND" \
    "$BACKUP_LAUNCHER_DIR/Desktop-启动LinkDock-$BUILD_STAMP.command"
fi
if [[ -e "$LEGACY_DESKTOP_COMMAND" ]]; then
  mv \
    "$LEGACY_DESKTOP_COMMAND" \
    "$BACKUP_LAUNCHER_DIR/Desktop-启动远程手机连接-$BUILD_STAMP.command"
fi
install -m 755 \
  "$PROJECT_ROOT/script/local_launcher/RemotePhoneLink.command" \
  "$DESKTOP_COMMAND"
test -x "$DESKTOP_COMMAND"

# Provide a native, double-clickable launcher even without a Developer ID.
# `osacompile` creates a locally trusted AppleScript applet which starts the
# verified LinkDock binary through the private launcher without opening Terminal.
if [[ -e "$DESKTOP_LAUNCHER_APP" ]]; then
  mv \
    "$DESKTOP_LAUNCHER_APP" \
    "$BACKUP_LAUNCHER_DIR/Desktop-启动LinkDock-$BUILD_STAMP.app"
fi
/usr/bin/osacompile \
  -o "$DESKTOP_LAUNCHER_APP" \
  "$PROJECT_ROOT/script/local_launcher/RemotePhoneLinkLauncher.applescript"
/usr/bin/ditto \
  "$PROJECT_ROOT/script/local_launcher/Info.plist" \
  "$DESKTOP_LAUNCHER_APP/Contents/Info.plist"
/usr/bin/ditto \
  "$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/AppIcon.icns" \
  "$DESKTOP_LAUNCHER_APP/Contents/Resources/applet.icns"
test -x "$DESKTOP_LAUNCHER_APP/Contents/MacOS/applet"

if [[ -n "$SIGNING_IDENTITY" ]]; then
  echo "已安装：$INSTALLED_APP"
  echo "桌面 App：$DESKTOP_APP"
else
  echo "已安装桌面启动器：$DESKTOP_LAUNCHER_APP"
  echo "备用命令入口：$DESKTOP_COMMAND"
  echo "提示：未配置 Developer ID，已保留可签名的 dist App，未安装会被 Finder 拦截的未签名 .app。"
  echo "双击桌面的‘启动 LinkDock’即可打开管理窗口，无需 Terminal。"
fi
echo "本机运行文件：$SUPPORT_APP_DIR/$APP_NAME"

# A SwiftUI WindowGroup must be started by the interactive, Finder-approved
# desktop command on this Mac. A detached background launcher can be alive yet
# fail to create a visible management window, so use the same path as a user
# double-click after installation.
/usr/bin/open "$DESKTOP_LAUNCHER_APP" >/dev/null 2>&1 || true
