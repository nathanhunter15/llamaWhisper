#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift.sh test -c release -j "${JOBS:-4}"
Scripts/build.sh --package-only
app=dist/llamaWhisper.app
binary="$app/Contents/MacOS/llamaWhisper"
test "$(lipo -archs "$binary")" = arm64
codesign --verify --deep --strict "$app"
# Fail if the packaged binary needs Homebrew, a checkout or a separate runtime.
otool -L "$binary" | awk 'NR>1 && $1 !~ /^(\/System\/Library\/|\/usr\/lib\/)/ { print "External dependency", $1; bad=1 } END { exit bad }'
if find "$app" \( -iname '*.wav' -o -iname '*.m4a' -o -iname '*.mlmodelc' -o -name 'Voices.json' -o -name 'Recording.json' \) | grep -q .; then
  echo "Unexpected library data in application." >&2
  exit 1
fi
