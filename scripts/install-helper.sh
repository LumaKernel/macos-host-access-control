#!/bin/bash
# hacd（root デーモン）と hac（CLI）をインストールする。
#   sudo ./scripts/install-helper.sh build/HostAccessControl.app
# アプリの「ヘルパーをインストール」からも同じスクリプトが呼ばれる（アプリ同梱版）。
# パスやラベルを変えたら HelperInstaller.swift / IPCPaths / com.lumakernel.hacd.plist も合わせること。
set -euo pipefail

APP="${1:?使い方: install-helper.sh <HostAccessControl.app のパス>}"
LABEL=com.lumakernel.hacd
HELPER=/Library/PrivilegedHelperTools/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist

if [ "$(id -u)" != 0 ]; then
  echo "root で実行してください（sudo）" >&2
  exit 1
fi
for f in "$APP/Contents/MacOS/hacd" "$APP/Contents/MacOS/hac" "$APP/Contents/Resources/$LABEL.plist"; do
  [ -f "$f" ] || { echo "見つかりません: $f" >&2; exit 1; }
done

if launchctl print "system/$LABEL" >/dev/null 2>&1; then
  launchctl bootout "system/$LABEL" || true
  for _ in $(seq 1 50); do
    launchctl print "system/$LABEL" >/dev/null 2>&1 || break
    sleep 0.1
  done
fi

# アプリのバンドル（ユーザーが書き換えられる場所）からは直接起動せず、root 所有の場所へコピーする。
install -d -m 755 -o root -g wheel /Library/PrivilegedHelperTools
install -m 755 -o root -g wheel "$APP/Contents/MacOS/hacd" "$HELPER"
install -m 644 -o root -g wheel "$APP/Contents/Resources/$LABEL.plist" "$PLIST"
install -d -m 755 /usr/local/bin
install -m 755 -o root -g wheel "$APP/Contents/MacOS/hac" /usr/local/bin/hac

launchctl bootstrap system "$PLIST"
echo "インストールしました。ログ: /var/log/hacd.log  状態: hac status"
