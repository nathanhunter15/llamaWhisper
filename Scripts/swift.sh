#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
# Some CLT upgrades leave an obsolete private PackageDescription interface.
# Use the shipped public interface in an isolated copy, never edit system files.
pm="$(dirname "$(xcrun -f swiftc)")/../lib/swift/pm"
module="$pm/ManifestAPI/PackageDescription.swiftmodule/arm64-apple-macos"
if [[ -f "$module.private.swiftinterface" && "$module.swiftinterface" -nt "$module.private.swiftinterface" ]]; then
  export SWIFTPM_CUSTOM_LIBS_DIR="$PWD/.build/pm"
  mkdir -p "$SWIFTPM_CUSTOM_LIBS_DIR"
  rsync -a --exclude='*.private.swiftinterface' "$pm/" "$SWIFTPM_CUSTOM_LIBS_DIR/"
fi
include="$(cd "$(dirname "$(xcrun -f swiftc)")/../include" && pwd)/swift"
if [[ -f "$include/bridging.modulemap" && -f "$include/module.modulemap" ]]; then
  mkdir -p .build
  echo '// Ignore duplicate SwiftBridging module' > .build/empty.modulemap
  overlay="$PWD/.build/fix-clt.json"
  echo "{\"version\":0,\"roots\":[{\"type\":\"file\",\"name\":\"$include/module.modulemap\",\"external-contents\":\"$PWD/.build/empty.modulemap\"}]}" > "$overlay"
  exec swift "$@" -Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc "$overlay" -Xswiftc -vfsoverlay -Xswiftc "$overlay"
fi
exec swift "$@"
