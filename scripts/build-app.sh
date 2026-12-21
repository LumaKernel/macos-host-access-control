#!/bin/bash
# build/HostAccessControl.app を作る（アドホック署名）。
# バンドル構成を変えたら HelperInstaller.swift と install-helper.sh のパスも合わせること。
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --product hacd
swift build -c "$CONFIG" --product hac
swift build -c "$CONFIG" --product HostAccessControl
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP=build/HostAccessControl.app
if [ -e "$APP" ]; then
  trash "$APP"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/HostAccessControl" "$BIN/hacd" "$BIN/hac" "$APP/Contents/MacOS/"
cp Resources/com.lumakernel.hacd.plist scripts/install-helper.sh scripts/uninstall-helper.sh "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/"*.sh

codesign --force --sign - "$APP/Contents/MacOS/hacd" "$APP/Contents/MacOS/hac"
codesign --force --sign - "$APP"
echo "$APP"
