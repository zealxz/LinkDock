#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS_DIR="$PROJECT_ROOT/Sources/RemotePhoneLink/Resources/Tools"
CACHE_DIR="$PROJECT_ROOT/.build/tool-cache"

SCRCPY_VERSION="4.1"
SCRCPY_ARCHIVE="scrcpy-macos-aarch64-v4.1.tar.gz"
SCRCPY_URL="https://github.com/Genymobile/scrcpy/releases/download/v4.1/$SCRCPY_ARCHIVE"
SCRCPY_SHA256="20fd47c9014dd5e0fa77091f3cb7adbda8445a360c4584aeaa0150b5b3988ff3"

PLATFORM_TOOLS_VERSION="37.0.0"
PLATFORM_TOOLS_ARCHIVE="platform-tools-latest-darwin.zip"
PLATFORM_TOOLS_URL="https://dl.google.com/android/repository/$PLATFORM_TOOLS_ARCHIVE"
PLATFORM_TOOLS_SHA256="094a1395683c509fd4d48667da0d8b5ef4d42b2abfcd29f2e8149e2f989357c7"

configure_system_proxy() {
  if [[ -n "${HTTPS_PROXY:-${https_proxy:-}}" ]]; then
    return
  fi

  local proxy_settings proxy_enabled proxy_host proxy_port
  proxy_settings="$(scutil --proxy 2>/dev/null || true)"
  proxy_enabled="$(awk '/HTTPSEnable[[:space:]]*:/ {print $3; exit}' <<< "$proxy_settings")"
  proxy_host="$(awk '/HTTPSProxy[[:space:]]*:/ {print $3; exit}' <<< "$proxy_settings")"
  proxy_port="$(awk '/HTTPSPort[[:space:]]*:/ {print $3; exit}' <<< "$proxy_settings")"

  if [[ "$proxy_enabled" == "1" && -n "$proxy_host" && -n "$proxy_port" ]]; then
    export HTTPS_PROXY="http://$proxy_host:$proxy_port"
    export HTTP_PROXY="$HTTPS_PROXY"
  fi
}

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "此构建仅支持 Apple 芯片（arm64）。" >&2
  exit 1
fi

mkdir -p "$TOOLS_DIR" "$CACHE_DIR"
configure_system_proxy

download() {
  local source_url="$1"
  local destination="$2"
  curl --fail --location --retry 5 --retry-all-errors --retry-delay 2 \
    --continue-at - --connect-timeout 20 --max-time 900 \
    --output "$destination" "$source_url"
}

if [[ ! -x "$TOOLS_DIR/scrcpy/scrcpy" ]]; then
  SCRCPY_CACHE="$CACHE_DIR/$SCRCPY_ARCHIVE"
  download "$SCRCPY_URL" "$SCRCPY_CACHE"
  ACTUAL_SCRCPY_SHA="$(shasum -a 256 "$SCRCPY_CACHE" | awk '{print $1}')"
  if [[ "$ACTUAL_SCRCPY_SHA" != "$SCRCPY_SHA256" ]]; then
    # 断点续传可能在损坏的缓存上继续写入，先删缓存完整重下一次再判定。
    echo "scrcpy 缓存校验失败，清除缓存后重新下载…" >&2
    rm -f "$SCRCPY_CACHE"
    download "$SCRCPY_URL" "$SCRCPY_CACHE"
    ACTUAL_SCRCPY_SHA="$(shasum -a 256 "$SCRCPY_CACHE" | awk '{print $1}')"
  fi
  if [[ "$ACTUAL_SCRCPY_SHA" != "$SCRCPY_SHA256" ]]; then
    echo "scrcpy 下载包 SHA-256 不匹配。" >&2
    exit 1
  fi

  EXTRACT_DIR="$(mktemp -d)"
  trap 'rm -rf "$EXTRACT_DIR"' EXIT
  tar -xzf "$SCRCPY_CACHE" -C "$EXTRACT_DIR"
  SCRCPY_BINARY="$(find "$EXTRACT_DIR" -type f -name scrcpy -perm -111 -print -quit)"
  if [[ -z "$SCRCPY_BINARY" ]]; then
    echo "scrcpy 下载包结构无效。" >&2
    exit 1
  fi
  rm -rf "$TOOLS_DIR/scrcpy"
  mkdir -p "$TOOLS_DIR/scrcpy"
  cp -R "$(dirname "$SCRCPY_BINARY")/." "$TOOLS_DIR/scrcpy/"
fi

if [[ ! -x "$TOOLS_DIR/platform-tools/adb" ]]; then
  PLATFORM_CACHE="$CACHE_DIR/$PLATFORM_TOOLS_ARCHIVE"
  download "$PLATFORM_TOOLS_URL" "$PLATFORM_CACHE"

  ACTUAL_PLATFORM_SHA="$(shasum -a 256 "$PLATFORM_CACHE" | awk '{print $1}')"
  if [[ "$ACTUAL_PLATFORM_SHA" != "$PLATFORM_TOOLS_SHA256" ]]; then
    # 断点续传可能在损坏的缓存上继续写入，先删缓存完整重下一次再判定。
    echo "Platform-Tools 缓存校验失败，清除缓存后重新下载…" >&2
    rm -f "$PLATFORM_CACHE"
    download "$PLATFORM_TOOLS_URL" "$PLATFORM_CACHE"
    ACTUAL_PLATFORM_SHA="$(shasum -a 256 "$PLATFORM_CACHE" | awk '{print $1}')"
  fi
  if [[ "$ACTUAL_PLATFORM_SHA" != "$PLATFORM_TOOLS_SHA256" ]]; then
    echo "Platform-Tools 下载包 SHA-256 不匹配。" >&2
    echo "注意：$PLATFORM_TOOLS_URL 指向‘latest’，上游发布新版后需同步更新" >&2
    echo "PLATFORM_TOOLS_VERSION 与 PLATFORM_TOOLS_SHA256（实际值：$ACTUAL_PLATFORM_SHA）。" >&2
    exit 1
  fi

  PLATFORM_EXTRACT_DIR="$(mktemp -d)"
  trap 'rm -rf "$PLATFORM_EXTRACT_DIR"' EXIT
  unzip -q "$PLATFORM_CACHE" -d "$PLATFORM_EXTRACT_DIR"
  SOURCE_PROPERTIES="$PLATFORM_EXTRACT_DIR/platform-tools/source.properties"
  if [[ ! -f "$SOURCE_PROPERTIES" ]] || \
     ! grep -Eq "Pkg.Revision[[:space:]]*=[[:space:]]*$PLATFORM_TOOLS_VERSION" "$SOURCE_PROPERTIES"; then
    echo "Platform-Tools 不是固定的稳定版 $PLATFORM_TOOLS_VERSION。" >&2
    exit 1
  fi

  rm -rf "$TOOLS_DIR/platform-tools"
  cp -R "$PLATFORM_EXTRACT_DIR/platform-tools" "$TOOLS_DIR/platform-tools"
  printf '%s\n' "$ACTUAL_PLATFORM_SHA" > "$CACHE_DIR/platform-tools-$PLATFORM_TOOLS_VERSION.sha256"
fi

chmod +x "$TOOLS_DIR/scrcpy/scrcpy" "$TOOLS_DIR/platform-tools/adb"

echo "运行组件已就绪：scrcpy $SCRCPY_VERSION / Platform-Tools $PLATFORM_TOOLS_VERSION"
