#!/bin/bash
# AlphaRemote 编译 IPA 脚本（必须在装有完整版 Xcode 的 macOS 上运行）
#
# 用法：
#   bash Tools/build_ipa.sh                    # 生成未签名 IPA → dist/AlphaRemote-unsigned.ipa
#   bash Tools/build_ipa.sh --signed <TEAM_ID> # 用本机 Xcode 已登录的 Apple ID 自动签名，导出可直装 IPA → dist/AlphaRemote-signed.ipa
#   bash Tools/build_ipa.sh --help
#
# 说明：
#   · 未签名 IPA 交给 SideStore / AltStore / 爱思助手 / iLoader，用你自己的 Apple ID 签名安装；
#   · --signed 需要 Xcode → Settings → Accounts 里登录过 Apple ID，并允许 Xcode 自动管理描述文件；
#   · 免费个人账号签名的 App 7 天后过期，过期重签即可。
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
PROJECT="AlphaRemote.xcodeproj"
SCHEME="AlphaRemote"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
MODE="unsigned"
TEAM_ID=""

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --signed)
      MODE="signed"
      if [ $# -ge 2 ] && [ "${2#--}" = "$2" ]; then TEAM_ID="$2"; shift; fi
      ;;
    --signed=*) MODE="signed"; TEAM_ID="${1#--signed=}" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数：$1（用 --help 查看用法）" >&2; exit 2 ;;
  esac
  shift
done

# ---------- 环境检查 ----------
if ! xcode-select -p 2>/dev/null | grep -q "Xcode"; then
  echo "❌ 没有找到完整版 Xcode（当前开发目录：$(xcode-select -p 2>/dev/null || echo 未设置)）。"
  echo "   编译 iOS App 必须安装 Xcode（App Store 搜索 Xcode，或 https://developer.apple.com/xcode/）。"
  echo "   没有 Xcode / 不想在本机装 Xcode：用 .github/workflows/build-ipa.yml 在 GitHub Actions 云端编译（见 README 第 2 节）。"
  exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "❌ xcodebuild 不可用，请先执行：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  echo "❌ 找不到 iOS SDK：请打开一次 Xcode，等它完成组件安装（Xcode → Settings → Components）后再试。"
  exit 1
fi

echo "== 环境 =="
xcodebuild -version | sed 's/^/   /'
echo "   iOS SDK: $(xcrun --sdk iphoneos --show-sdk-path)"

mkdir -p "$BUILD_DIR" "$DIST_DIR"
XCARCHIVE="$BUILD_DIR/$SCHEME.xcarchive"
DD="$BUILD_DIR/DerivedData"
LOG="$BUILD_DIR/archive.log"

# run_archive [额外传给 xcodebuild 的参数...]
run_archive() {
  rm -rf "$XCARCHIVE"
  echo "== 归档 $SCHEME（Release，generic/platform=iOS）=="
  if ! xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
        -destination 'generic/platform=iOS' \
        -archivePath "$XCARCHIVE" -derivedDataPath "$DD" \
        -allowProvisioningUpdates "$@" archive > "$LOG" 2>&1; then
    echo "❌ 归档失败，日志 $LOG 最后 40 行："
    tail -n 40 "$LOG"
    exit 1
  fi
  echo "   完成：$XCARCHIVE"
  if grep -q "warning:" "$LOG"; then
    echo "   （日志里有 $(grep -c 'warning:' "$LOG") 条 warning，详情见 $LOG）"
  fi
}

if [ "$MODE" = "unsigned" ]; then
  run_archive CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS="" DEVELOPMENT_TEAM=""
  APP="$XCARCHIVE/Products/Applications/$SCHEME.app"
  [ -d "$APP" ] || { echo "❌ 归档里找不到 $APP"; exit 1; }

  STAGE="$BUILD_DIR/ipa_stage"
  rm -rf "$STAGE"; mkdir -p "$STAGE/Payload"
  cp -R "$APP" "$STAGE/Payload/"
  OUT="$DIST_DIR/$SCHEME-unsigned.ipa"
  rm -f "$OUT"
  ( cd "$STAGE" && zip -qr -X "$OUT" Payload )
  cp "$OUT" "$ROOT/$SCHEME-unsigned.ipa"

  echo ""
  echo "✅ 已生成未签名 IPA："
  echo "   $OUT"
  echo "   -> 用 SideStore / AltStore / 爱思助手 / iLoader 安装，并用你自己的 Apple ID 签名（免费账号 7 天有效）"
  unzip -l "$OUT" | grep -E "Payload/[^/]+\.app/(Info\.plist|$SCHEME)$" | sed 's/^/   /' || true
else
  # ---------- 签名模式 ----------
  if [ -z "$TEAM_ID" ]; then
    echo "❌ --signed 需要 10 位 Team ID：bash Tools/build_ipa.sh --signed ABCDE12345"
    echo "   Team ID 在 Xcode → Settings → Accounts → 选中你的 Apple ID → 右侧 Team 列表里能看到。"
    echo "   没有 Team / 不想签名：运行不带参数的版本，生成未签名 IPA。"
    exit 2
  fi
  run_archive DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic

  EXPORT_DIR="$BUILD_DIR/export_signed"
  PLIST="$BUILD_DIR/ExportOptions.plist"
  rm -rf "$EXPORT_DIR"; mkdir -p "$EXPORT_DIR"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key><string>export</string>
	<key>method</key><string>development</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM_ID</string>
	<key>stripSwiftSymbols</key><true/>
	<key>compileBitcode</key><false/>
	<key>manageAppVersionAndBuildNumber</key><true/>
</dict>
</plist>
EOF
  echo "== 导出已签名 IPA =="
  if ! xcodebuild -exportArchive -archivePath "$XCARCHIVE" -exportOptionsPlist "$PLIST" \
        -exportPath "$EXPORT_DIR" -allowProvisioningUpdates > "$BUILD_DIR/export.log" 2>&1; then
    echo "❌ 导出失败，日志 $BUILD_DIR/export.log 最后 40 行："
    tail -n 40 "$BUILD_DIR/export.log"
    echo "   常见原因：Team ID 不对 / Xcode 里没有登录 Apple ID / 没在 Xcode 里先成功运行过一次。"
    echo "   处理：用 Xcode 打开工程 → Signing & Capabilities 选好 Team → 连手机运行一次 → 再重跑本脚本。"
    exit 1
  fi
  SRC="$EXPORT_DIR/$SCHEME.ipa"
  [ -f "$SRC" ] || { echo "❌ 导出目录里没有 $SRC"; ls -la "$EXPORT_DIR"; exit 1; }
  OUT="$DIST_DIR/$SCHEME-signed.ipa"
  cp "$SRC" "$OUT"
  cp "$SRC" "$ROOT/$SCHEME-signed.ipa"

  echo ""
  echo "✅ 已生成已签名 IPA：$OUT"
  echo "   -> 用爱思助手 / iLoader / Apple Configurator 直接安装；免费账号 7 天内有效"
fi