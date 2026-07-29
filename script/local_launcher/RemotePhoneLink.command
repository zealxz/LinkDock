#!/bin/zsh
set -eu

launcher_path="$HOME/Library/Application Support/远程手机连接/Launcher/launch.sh"

if [[ ! -x "$launcher_path" ]]; then
    print -u2 -- "LinkDock尚未安装完整，请重新运行本地安装器。"
    exit 1
fi

# Finder opens .command files through the system-signed Terminal app. Start
# the SwiftUI window in that interactive session, then the app keeps running
# even after the small Terminal window is closed.
exec /bin/zsh "$launcher_path" --foreground
