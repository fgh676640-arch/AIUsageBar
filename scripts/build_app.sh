#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="AIUsageBar"
BUNDLE_ID="com.aiusagebar.app"
VERSION="1.0.0"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

INSTALL=false
OPEN_APP=false
MAKE_DMG=false
UNIVERSAL=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=true ;;
    --open) OPEN_APP=true ;;
    --dmg) MAKE_DMG=true ;;
    --universal) UNIVERSAL=true ;;
    *)
      echo "사용법: $0 [--install] [--open] [--dmg] [--universal]"
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "오류: 이 빌드 스크립트는 macOS(Xcode Command Line Tools 포함)에서 실행해야 합니다."
  exit 1
fi

echo "==> [1/4] Swift 릴리즈 빌드 실행 중..."
cd "$ROOT_DIR"
if [[ "$UNIVERSAL" == "true" ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
else
  swift build -c release
  BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
fi
if [[ ! -f "$BIN_PATH" ]]; then
  echo "오류: 빌드된 바이너리를 찾을 수 없습니다: $BIN_PATH"
  exit 1
fi

echo "==> [2/4] $APP_NAME.app 번들 구성 중..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ko</string>
    <key>CFBundleDisplayName</key>
    <string>AI 사용량 모니터</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> [3/4] 앱 아이콘(AppIcon.icns) 생성 중..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
if swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR" 2>/dev/null; then
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns" || true
fi
rm -rf "$ICONSET_DIR"

echo "==> [4/4] 로컬 코드 서명 적용 중..."
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo ""
echo "빌드 완료: $APP_BUNDLE"

if [[ "$MAKE_DMG" == "true" ]]; then
  "$ROOT_DIR/scripts/build_dmg.sh" --skip-app-build
fi

if [[ "$INSTALL" == "true" ]]; then
  echo "==> /Applications/$APP_NAME.app 으로 설치 중..."
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
  echo "설치 완료: /Applications/$APP_NAME.app"
  if [[ "$OPEN_APP" == "true" ]]; then
    open "/Applications/$APP_NAME.app"
  fi
elif [[ "$OPEN_APP" == "true" ]]; then
  open "$APP_BUNDLE"
fi
