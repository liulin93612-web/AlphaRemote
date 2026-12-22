#!/bin/bash
# 运行 CameraStore 端到端自测：编译 Core + CameraStore + PhotoLibrarySaver + 测试程序，
# 启动模拟相机（默认参数风格），连接 127.0.0.1 跑完整流程。
set -e
cd "$(dirname "$0")/.."

SDK=$(xcrun --show-sdk-path --sdk macosx)
OUT=/tmp/alpharemote_storetest
mkdir -p "$OUT"
ASSETS=/tmp/alpharemote_test/assets
PORT="${1:-15740}"

echo "== 编译 CameraStore 测试程序 =="
swiftc -Onone -swift-version 5 -sdk "$SDK" -target arm64-apple-macos14.0 \
  AlphaRemote/Core/*.swift AlphaRemote/CameraStore.swift AlphaRemote/PhotoLibrarySaver.swift \
  Tools/StoreTest/main.swift -o "$OUT/store_test" 2>&1 | grep -v "warning:" | grep -v "^ " | grep -v "^$" | grep -v "^[0-9]* |" || true

if [ ! -x "$OUT/store_test" ]; then
  echo "编译失败"; exit 1
fi

MOCK_PID=""
cleanup() { [ -n "$MOCK_PID" ] && kill -9 "$MOCK_PID" 2>/dev/null || true; }
trap cleanup EXIT

if lsof -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "端口 $PORT 已被占用："
  lsof -iTCP:"$PORT" -sTCP:LISTEN
  exit 1
fi

rm -f "$OUT/ready"
python3 Tools/mock_camera.py --port "$PORT" --assets "$ASSETS" --ready-file "$OUT/ready" --quiet > "$OUT/mock.log" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 50); do [ -f "$OUT/ready" ] && break; sleep 0.1; done
if [ ! -f "$OUT/ready" ]; then
  echo "模拟相机启动失败"; cat "$OUT/mock.log"; kill -9 "$MOCK_PID" 2>/dev/null || true; MOCK_PID=""; exit 1
fi

set +e
"$OUT/store_test" "$PORT"
CODE=$?
set -e
kill -9 "$MOCK_PID" 2>/dev/null || true
wait "$MOCK_PID" 2>/dev/null || true
MOCK_PID=""
exit $CODE