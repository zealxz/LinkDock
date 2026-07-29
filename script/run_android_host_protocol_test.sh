#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JDK_ROOT="$PROJECT_ROOT/.toolchains/jdk-17"
OUTPUT_ROOT="$PROJECT_ROOT/.build/android-host-protocol-test"

if [[ ! -x "$JDK_ROOT/bin/javac" ]]; then
  echo "缺少项目内 JDK 17；请先运行 bootstrap_android_host.sh" >&2
  exit 1
fi

rm -rf "$OUTPUT_ROOT"
mkdir -p "$OUTPUT_ROOT"
"$JDK_ROOT/bin/javac" \
  -d "$OUTPUT_ROOT" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/PairingProtocol.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/HostSessionProtocol.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/BinaryVideoProtocol.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/BinaryAudioProtocol.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/UdpDiscoveryResponder.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/HostNotificationIdentifiers.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/ScreenFrameHub.java" \
  "$PROJECT_ROOT/AndroidHost/app/src/main/java/com/local/remotephonelink/host/HostProtocolServer.java" \
  "$PROJECT_ROOT/AndroidHost/tools/HostProtocolSelfTest.java"
"$JDK_ROOT/bin/java" \
  -cp "$OUTPUT_ROOT" \
  com.local.remotephonelink.host.HostProtocolSelfTest
