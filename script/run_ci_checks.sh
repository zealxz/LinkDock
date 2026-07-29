#!/usr/bin/env bash
# 一键本地 CI：聚合 Mac 端与 Android Host 的全部构建与测试验证。
# 任何一步失败立即退出并给出明确的步骤名，便于日常提交前自检或接入远程 CI。
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

PASSED=()
SKIPPED=()
# REMOTE_PHONE_CI_STRICT=1 时，任何被跳过的步骤都让 CI 失败，
# 用于发布前确保全部验证真正执行过。
STRICT="${REMOTE_PHONE_CI_STRICT:-0}"

run_step() {
  local name="$1"
  shift
  echo "==> ${name}"
  if "$@"; then
    PASSED+=("$name")
  else
    echo "✗ 失败：${name}" >&2
    exit 1
  fi
}

run_step "Swift 构建" swift build

# 仅安装 CommandLineTools 的机器上 swift test 会静默地不执行任何用例。
# 检查输出中是否真正跑了测试，避免把“零执行”当作通过。
echo "==> Swift Testing 测试"
SWIFT_TEST_OUTPUT="$(swift test 2>&1)" || {
  echo "$SWIFT_TEST_OUTPUT" | tail -40
  echo "✗ 失败：Swift Testing 测试" >&2
  exit 1
}
if echo "$SWIFT_TEST_OUTPUT" | grep -qE "Test run with [0-9]+ test|Executed [0-9]+ test|◇"; then
  PASSED+=("Swift Testing 测试")
else
  echo "提示：当前工具链未执行 Swift Testing 用例（CommandLineTools 限制），由独立自检断言覆盖。"
  SKIPPED+=("Swift Testing 测试（工具链未执行用例）")
fi

run_step "独立自检断言" ./script/run_self_tests.sh
run_step "Android Host 协议自检" ./script/run_android_host_protocol_test.sh
run_step "Android Host 编译冒烟测试（-Werror）" ./script/run_android_host_compile_smoke_test.sh

if [[ -x "$PROJECT_ROOT/.toolchains/jdk-17/bin/java" ]]; then
  run_step "Android Host 单元测试" env JAVA_HOME="$PROJECT_ROOT/.toolchains/jdk-17" \
    bash -c 'cd AndroidHost && ./gradlew testDebugUnitTest --console=plain -q'
else
  echo "跳过 Android Host 单元测试：缺少 .toolchains/jdk-17（先运行 bootstrap_android_host.sh）"
  SKIPPED+=("Android Host 单元测试（缺少 JDK）")
fi

echo ""
if [[ ${#SKIPPED[@]} -gt 0 ]]; then
  echo "通过 ${#PASSED[@]} 步，跳过 ${#SKIPPED[@]} 步："
  for name in "${PASSED[@]}"; do
    echo "  ✓ ${name}"
  done
  for name in "${SKIPPED[@]}"; do
    echo "  ⊘ 跳过：${name}"
  done
  if [[ "$STRICT" == "1" ]]; then
    echo "✗ 严格模式：存在被跳过的验证步骤。" >&2
    exit 1
  fi
else
  echo "全部通过（${#PASSED[@]} 步）："
  for name in "${PASSED[@]}"; do
    echo "  ✓ ${name}"
  done
fi
