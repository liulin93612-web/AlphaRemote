#!/bin/bash
# 运行 AlphaRemote 协议层自测：编译 Core + 测试程序，启动模拟相机，跑 3 种参数风格。
set -e
cd "$(dirname "$0")/.."

SDK=$(xcrun --show-sdk-path --sdk macosx)
OUT=/tmp/alpharemote_test
mkdir -p "$OUT"
ASSETS="$OUT/assets"
PORT="${1:-15740}"

echo "== 编译协议测试程序 =="
swiftc -Onone -swift-version 5 -sdk "$SDK" -target arm64-apple-macos14.0 \
  AlphaRemote/Core/*.swift Tools/ProtocolTest/main.swift -o "$OUT/ptp_test"

MOCK_PID=""
cleanup() { [ -n "$MOCK_PID" ] && kill -9 "$MOCK_PID" 2>/dev/null || true; }
trap cleanup EXIT

run_case() {
  local name="$1"; shift
  echo ""
  echo "================ CASE: $name ================"
  rm -f "$OUT/ready"
  python3 Tools/mock_camera.py --port "$PORT" --assets "$ASSETS" --ready-file "$OUT/ready" "$@" > "$OUT/mock_$name.log" 2>&1 &
  MOCK_PID=$!
  for _ in $(seq 1 50); do [ -f "$OUT/ready" ] && break; sleep 0.1; done
  if [ ! -f "$OUT/ready" ]; then
    echo "模拟相机启动失败"; cat "$OUT/mock_$name.log"; kill -9 $MOCK_PID 2>/dev/null || true; MOCK_PID=""; exit 1
  fi
  if ! "$OUT/ptp_test" "$PORT" "$ASSETS"; then
    echo "CASE FAILED: $name"; echo "---- mock 日志 ----"; cat "$OUT/mock_$name.log"
    kill -9 $MOCK_PID 2>/dev/null || true; MOCK_PID=""; exit 1
  fi
  kill -9 $MOCK_PID 2>/dev/null || true
  wait $MOCK_PID 2>/dev/null || true
  MOCK_PID=""
  sleep 0.3
}

run_case default
run_case one_param --one-param-only
run_case no_caps --no-caps

echo ""
echo "ALL CASES PASSED"