#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/Icon.iconset
extra=()
if [[ -f .build/fix-clt.json ]]; then extra=(-vfsoverlay "$PWD/.build/fix-clt.json"); fi
swiftc "${extra[@]}" Scripts/Icon.swift -o .build/draw-icon
.build/draw-icon .build/Icon.iconset
iconutil -c icns -o Resources/AppIcon.icns .build/Icon.iconset
