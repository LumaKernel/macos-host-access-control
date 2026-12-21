#!/bin/bash
# build/HostAccessControl.app を作る（アドホック署名）。
# バンドル構成を変えたら HelperInstaller.swift と install-helper.sh のパスも合わせること。
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"

# バージョンの正本は VERSION（整数のみ）。Swift 側の写しと食い違っていたら止める。
VERSION_NUMBER="$(tr -d '[:space:]' < VERSION)"
if ! grep -q "public static let number = $VERSION_NUMBER$" Sources/HACCore/Version.swift; then
  echo "VERSION ($VERSION_NUMBER) と Sources/HACCore/Version.swift が一致しません" >&2
  exit 1
fi

swift build -c "$CONFIG" --product hacd
swift build -c "$CONFIG" --product hac
swift build -c "$CONFIG" --product HostAccessControl
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP=build/HostAccessControl.app
if [ -e "$APP" ]; then
  # 手元ではゴミ箱へ、CI など trash が無い環境では削除する。
  if command -v trash >/dev/null; then trash "$APP"; else rm -rf "$APP"; fi
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION_NUMBER.0.0" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION_NUMBER" "$APP/Contents/Info.plist"
cp "$BIN/HostAccessControl" "$BIN/hacd" "$BIN/hac" "$APP/Contents/MacOS/"
cp Resources/com.lumakernel.hacd.plist scripts/install-helper.sh scripts/uninstall-helper.sh "$APP/Contents/Resources/"
chmod +x "$APP/Contents/Resources/"*.sh

# アイコンは scripts/make-icon.swift から毎回描く（画像ファイルはリポジトリに置かない）。
# ファイル名 AppIcon は Info.plist の CFBundleIconFile と揃えること。
ICONSET=build/AppIcon.iconset
if [ -e "$ICONSET" ]; then
  if command -v trash >/dev/null; then trash "$ICONSET"; else rm -rf "$ICONSET"; fi
fi
./scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP/Contents/MacOS/hacd" "$APP/Contents/MacOS/hac"
codesign --force --sign - "$APP"
echo "$APP"
