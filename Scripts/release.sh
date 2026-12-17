#!/bin/bash
# Build only tracked files from the current commit. No uploads unless explicit
# --notarize is requested AND both signing variables have been configured.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  "") ;;
  --notarize) : "${SIGN_IDENTITY:?Set a Developer ID Application identity}" "${NOTARY_PROFILE:?Set your notarytool keychain profile}" ;;
  *) echo "Usage: Scripts/release.sh [--notarize]" >&2; exit 2 ;;
esac
git diff --quiet && git diff --cached --quiet || { echo "Commit tracked changes first." >&2; exit 1; }
source_dir="$PWD"
mkdir -p "$source_dir/dist"
stage="$(mktemp -d /private/tmp/llamawhisper-release.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
git archive HEAD | tar -x -C "$stage"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$stage/Resources/Info.plist")"
name="llamaWhisper-$version"
out="$source_dir/dist"
cd "$stage"
Scripts/check.sh
app="$stage/dist/llamaWhisper.app"
if LC_ALL=C grep -aqF "$HOME/" "$app/Contents/MacOS/llamaWhisper"; then
  echo "Found a home directory in the release binary. Check the build settings." >&2
  exit 1
fi
if [[ ${1:-} == --notarize ]]; then
  ditto -c -k --keepParent "$app" "$stage/submission.zip"
  xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute -vv "$app"
fi
ditto -c -k --norsrc --noextattr --keepParent "$app" "$out/$name-macOS-arm64.zip"
mkdir -p "$stage/unpacked"
ditto -x -k "$out/$name-macOS-arm64.zip" "$stage/unpacked"
codesign --verify --strict --deep "$stage/unpacked/llamaWhisper.app"
cd "$out"
unzip -tq "$name-macOS-arm64.zip"
shasum -a 256 "$name-macOS-arm64.zip" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
echo "Release written to $out"
