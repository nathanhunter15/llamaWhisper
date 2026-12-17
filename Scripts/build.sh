#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -m) == arm64 ]] || { echo "Build on an Apple silicon Mac." >&2; exit 1; }
if [[ ${1:-} != --package-only ]]; then
  Scripts/swift.sh build --product llamaWhisper -c release -j "${JOBS:-6}"
fi
app="$PWD/dist/llamaWhisper.app"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/llamaWhisper.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp .build/release/llamaWhisper "$bundle/Contents/MacOS/"
strip -S -x "$bundle/Contents/MacOS/llamaWhisper"
cp Resources/Info.plist "$bundle/Contents/"
cp -R Resources/AppIcon.icns Resources/Licences "$bundle/Contents/Resources/"
plutil -lint "$bundle/Contents/Info.plist"
identity="${SIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
  codesign --force --sign - --entitlements Resources/Entitlements.plist "$bundle"
else
  codesign --force --options runtime --timestamp --sign "$identity" --entitlements Resources/Entitlements.plist "$bundle"
fi
codesign --verify --strict --verbose=2 "$bundle"
if [[ -e "$app" ]]; then mv "$app" "$stage/old.app"; fi
mv "$bundle" "$app"
echo "$app"
