#!/bin/bash
# hacd を止めて削除し、pf のアンカーを空にする。設定（/Library/Application Support/HostAccessControl）は残す。
#   sudo ./scripts/uninstall-helper.sh
set -euo pipefail

LABEL=com.lumakernel.hacd
ANCHOR=com.apple/300.HostAccessControl

if [ "$(id -u)" != 0 ]; then
  echo "root で実行してください（sudo）" >&2
  exit 1
fi

launchctl bootout "system/$LABEL" 2>/dev/null || true
# hacd は終了時にルールを外さない（fail-closed）ので、ここで外す。
pfctl -a "$ANCHOR" -F rules 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL" /usr/local/bin/hac "/var/run/$LABEL.sock"
echo "削除しました。設定は /Library/Application Support/HostAccessControl に残っています。"
