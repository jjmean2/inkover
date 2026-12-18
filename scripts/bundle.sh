#!/bin/bash
# swift build 결과를 build/Inkover.app 으로 묶고 ad-hoc 서명한다.
# 추가 인자는 swift build 로 넘긴다 (Homebrew 는 --disable-sandbox 를 넘긴다).
set -euo pipefail
cd "$(dirname "$0")/.."

args=(-c release "$@")
if ! swift build "${args[@]}" --product Inkover; then
  # Xcode 없이 Command Line Tools 만 있으면 기본 빌드 시스템이 시작하지 못하는 버전이 있다 (27.2 에서 확인).
  echo "기본 빌드 시스템 실패, native 로 다시 시도합니다." >&2
  args+=(--build-system native)
  swift build "${args[@]}" --product Inkover
fi
bin="$(swift build "${args[@]}" --show-bin-path)"

app=build/Inkover.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Inkover" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
# ad-hoc 서명의 기본 신원은 빌드 해시라서, 그대로 두면 업데이트한 앱을 macOS 가 다른 앱으로 보고
# 로그인 항목 재등록을 거부한다. 번들 ID 를 신원으로 지정한다.
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)"
codesign --force --sign - --requirements "=designated => identifier \"$id\"" \
  --entitlements Resources/Inkover.entitlements "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
