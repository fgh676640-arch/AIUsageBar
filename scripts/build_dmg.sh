#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="AIUsageBar"
VERSION="1.0.0"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_STAGING="$BUILD_DIR/dmg-staging"
DMG_PATH="$BUILD_DIR/${APP_NAME}-${VERSION}.dmg"

SKIP_APP_BUILD=false
UNIVERSAL_FLAG=""
for arg in "$@"; do
  case "$arg" in
    --skip-app-build) SKIP_APP_BUILD=true ;;
    --universal) UNIVERSAL_FLAG="--universal" ;;
    *)
      echo "사용법: $0 [--skip-app-build] [--universal]"
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "오류: .dmg 생성은 macOS(hdiutil 및 Xcode Command Line Tools 포함)에서 실행해야 합니다."
  exit 1
fi

if [[ "$SKIP_APP_BUILD" != "true" ]]; then
  echo "==> [1/3] $APP_NAME.app 빌드 중..."
  if [[ -n "$UNIVERSAL_FLAG" ]]; then
    "$ROOT_DIR/scripts/build_app.sh" "$UNIVERSAL_FLAG"
  else
    "$ROOT_DIR/scripts/build_app.sh"
  fi
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "오류: $APP_BUNDLE 을 찾을 수 없습니다."
  exit 1
fi

echo "==> [2/3] DMG 스테이징 폴더 준비 중..."
rm -rf "$DMG_STAGING" "$DMG_PATH"
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"

echo "==> [3/3] 압축 DMG 이미지 생성 중 (hdiutil)..."
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$DMG_STAGING"

echo ""
echo "DMG 생성 완료: $DMG_PATH"
echo "더블클릭으로 마운트한 뒤 $APP_NAME.app 을 Applications 폴더로 드래그해 설치하세요."
