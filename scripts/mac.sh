#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
args=(-swift-version 5 -module-cache-path "$PWD/.build/cache")
# Some CLT installations contain two definitions of SwiftBridging.
inc="$(xcode-select -p)/usr/include/swift"
if grep -qs 'module SwiftBridging' "$inc/module.modulemap" && grep -qs 'module SwiftBridging' "$inc/bridging.modulemap"; then
  touch .build/blank
  printf '{"version":0,"roots":[{"type":"file","name":"%s/bridging.modulemap","external-contents":"%s/.build/blank"}]}' "$inc" "$PWD" > .build/overlay.json
  args+=(-vfsoverlay "$PWD/.build/overlay.json")
fi
if [[ "${1:-}" == test ]]; then
  swiftc "${args[@]}" ARC/Motion.swift ARC/Tracking.swift ARC/Video.swift Tests/Checks.swift -o .build/checks
  if [[ "${2:-}" != --build-only ]]; then .build/checks; fi
  exit
fi
app="ARC Preview.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O "${args[@]}" -target "$(uname -m)-apple-macos14.0" ARC/*.swift -o "$app/Contents/MacOS/ARC"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>ARC Preview</string>
<key>CFBundleExecutable</key><string>ARC</string>
<key>CFBundleIdentifier</key><string>local.arc.shotstudio.preview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
