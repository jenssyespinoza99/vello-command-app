#!/bin/bash
# Makes release/Vello-Command.dmg for Apple and Intel Macs. Usage: mac/build.sh 1.1.7
set -euo pipefail
cd "$(dirname "$0")/.."
V="$1"; APP="release/dmg/Vello Command.app"
rm -rf release/dmg release/icon.iconset; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" release/icon.iconset
for a in arm64 x86_64; do swiftc -Osize -whole-module-optimization -target "$a-apple-macos12.3" mac/main.swift -o "release/vc-$a"; done
lipo -create release/vc-arm64 release/vc-x86_64 -output "$APP/Contents/MacOS/Vello Command"
strip -x "$APP/Contents/MacOS/Vello Command"
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-mac.png --out release/icon.iconset/icon_${s}x${s}.png >/dev/null
  [ $s = 512 ] || sips -z $((s*2)) $((s*2)) build/icon-mac.png --out release/icon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns release/icon.iconset -o "$APP/Contents/Resources/icon.icns"
cp ui/offline.html "$APP/Contents/Resources/"
sed "s/__VERSION__/$V/g" mac/Info.plist > "$APP/Contents/Info.plist"
# No Apple developer account yet: signed for this Mac only, so macOS asks once on first open.
codesign --force --sign - --identifier com.jenssy.vellocommand "$APP"
ln -s /Applications release/dmg/Applications
hdiutil create -quiet -ov -volname "Vello Command" -srcfolder release/dmg -format ULMO release/Vello-Command.dmg
ls -l release/Vello-Command.dmg
