#!/bin/bash
# Installs release/Vello-Command.dmg the way a person would, opens it online and offline, and takes a picture of each.
set -uo pipefail
cd "$(dirname "$0")/.."
APP="/Applications/Vello Command.app"; BIN="Vello Command.app/Contents/MacOS"
hdiutil attach -nobrowse -mountpoint /tmp/vc release/Vello-Command.dmg >/dev/null && cp -R "/tmp/vc/Vello Command.app" /Applications/ || exit 1
codesign --verify --deep --strict "$APP" && echo "PASS signature intact" || exit 1
echo "Version $(defaults read "$APP/Contents/Info" CFBundleShortVersionString), $(lipo -archs "$APP/Contents/MacOS/Vello Command"), $(du -sh "$APP" | cut -f1) on disk"
snap() { screencapture -x -t jpg shot.jpg && sips -Z 1000 -s formatOptions 45 shot.jpg >/dev/null && echo "SHOT $1 $(base64 -i shot.jpg)"; }
defaults write com.jenssy.vellocommand day -bool true # the site starts in night mode here, so it should switch the frame back
open -a "$APP"; sleep 14
pgrep -fl "$BIN" && echo "PASS opens" || exit 1
[ "$(defaults read com.jenssy.vellocommand day)" = 0 ] && echo "PASS the frame follows the site" || { echo "FAIL the frame follows the site"; BAD=1; }
snap login; pkill -f "$BIN"; sleep 2
flush() { sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder; }
echo "127.0.0.1 vello-command-ivte.vercel.app" | sudo tee -a /etc/hosts >/dev/null; flush
defaults write com.jenssy.vellocommand day -bool true; open -a "$APP"; sleep 8; snap offline-day
sudo sed -i '' '/vello-command-ivte/d' /etc/hosts; flush
pgrep -f "$BIN" >/dev/null && echo "PASS stays open offline" || exit 1
[ -z "${BAD:-}" ]
