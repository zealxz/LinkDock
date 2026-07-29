#!/bin/zsh
set -eu

support_root="${HOME}/Library/Application Support/远程手机连接"
app_bundle="$support_root/App/LinkDock.app"
app_binary="$app_bundle/Contents/MacOS/RemotePhoneLink"
legacy_binary="$support_root/App/RemotePhoneLink"
resources_directory="$app_bundle/Contents/Resources"
log_file="${HOME}/Library/Logs/LinkDock-launcher.log"
launch_mode="${1:-detached}"
launch_lock="$support_root/Launcher/.launch.lock"

if [[ ! -x "$app_binary" || ! -d "$resources_directory" ]]; then
    print -r -- "LinkDock启动失败：缺少本机运行文件" >> "$log_file"
    exit 1
fi

find_running_pids() {
    local expected_command="$1"
    /bin/ps -ax -o pid= -o command= | /usr/bin/awk -v expected="$expected_command" '
        {
            pid = $1
            sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", $0)
            if (index($0, expected) == 1) {
                print pid
            }
        }
    '
}

# A double-click can start two Terminal launchers at once. mkdir is atomic, so
# only one of them performs the process hand-off below. Keep this lock only
# while the child is being spawned: a previous interrupted launcher must never
# leave a stale directory that prevents all later desktop launches.
if [[ -d "$launch_lock" ]]; then
    for _ in {1..4}; do
        /bin/sleep 0.1
        [[ ! -d "$launch_lock" ]] && break
    done
    /bin/rmdir "$launch_lock" >/dev/null 2>&1 || true
fi
if ! /bin/mkdir "$launch_lock" 2>/dev/null; then
    exit 0
fi

release_launch_lock() {
    /bin/rmdir "$launch_lock" >/dev/null 2>&1 || true
}

existing_pids=("${(@f)$(find_running_pids "$app_binary --start")}")
existing_pids=("${(@)existing_pids:#}")
if (( ${#existing_pids[@]} > 0 )); then
    # A previous interrupted installer could leave two copies alive. Preserve
    # the newest process (the one most likely to own the visible window) and
    # retire only older copies before asking the survivor to reveal itself.
    existing_pid="${existing_pids[-1]}"
    for duplicate_pid in "${existing_pids[@]}"; do
        [[ -z "$duplicate_pid" || "$duplicate_pid" == "$existing_pid" ]] && continue
        /bin/kill -TERM "$duplicate_pid" >/dev/null 2>&1 || true
    done
    /bin/kill -USR1 "$existing_pid" >/dev/null 2>&1 || true
    release_launch_lock
    exit 0
fi

# Older local builds ran a bare executable beside the bundle. If it survives
# an update it can open a second scrcpy session for the same phone, producing
# flicker and sending clicks to the wrong viewer. Retire only that exact legacy
# command before the current bundled app starts.
legacy_pids=("${(@f)$(find_running_pids "$legacy_binary --start")}")
legacy_pids=("${(@)legacy_pids:#}")
for legacy_pid in "${legacy_pids[@]}"; do
    [[ -z "$legacy_pid" ]] && continue
    /bin/kill -TERM "$legacy_pid" >/dev/null 2>&1 || true
done
for _ in {1..12}; do
    still_running=0
    for legacy_pid in "${legacy_pids[@]}"; do
        [[ -z "$legacy_pid" ]] && continue
        /bin/kill -0 "$legacy_pid" >/dev/null 2>&1 && still_running=1
    done
    [[ "$still_running" == "0" ]] && break
    /bin/sleep 0.1
done

if [[ "$launch_mode" == "--foreground" ]]; then
    # A SwiftUI WindowGroup must start in the interactive Terminal session so
    # macOS creates its first management window. AppDelegate ignores SIGHUP,
    # therefore the user may close that brief Terminal window afterward.
    release_launch_lock
    exec env REMOTE_PHONE_BUNDLE_RESOURCES_DIR="$resources_directory" \
        "$app_binary" \
        --start
fi

REMOTE_PHONE_BUNDLE_RESOURCES_DIR="$resources_directory" \
    /usr/bin/nohup \
    "$app_binary" \
    --start \
    >> "$log_file" 2>&1 &

# Give nohup a moment to register the child before another quick double-click
# checks the current process, then release the short-lived startup lock.
/bin/sleep 0.15
release_launch_lock
