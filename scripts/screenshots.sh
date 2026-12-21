#!/bin/bash
# README のスクリーンショットを docs/screenshots/ に撮る。
# アプリをデモモード（--demo、架空のデータ）で起動するので、実際のネットワークの情報は写らない。
# 表示するデータは Sources/HostAccessControl/Demo.swift。先に scripts/build-app.sh でビルドしておくこと。
# 画面収録の権限（システム設定 > プライバシーとセキュリティ）が、このスクリプトを動かす端末アプリに要る。
set -euo pipefail
cd "$(dirname "$0")/.."

APP_BIN=build/HostAccessControl.app/Contents/MacOS/HostAccessControl
OUT=docs/screenshots
mkdir -p "$OUT"

# capture <出力名> <ウィンドウのタイトル> <起動引数...>
capture() {
  local name="$1" title="$2"
  shift 2
  "$APP_BIN" --demo "$@" &
  local pid=$!
  local id=""
  for _ in $(seq 1 40); do
    sleep 0.25
    if id="$(./scripts/window-id.swift "$pid" "$title")"; then break; fi
    id=""
  done
  if [ -z "$id" ]; then
    kill "$pid"
    echo "ウィンドウ「$title」が見つかりません" >&2
    exit 1
  fi
  sleep 1 # 描画が落ち着くのを待つ
  screencapture -l "$id" "$OUT/$name.png"
  kill "$pid"
  wait "$pid" 2>/dev/null || true
  echo "$OUT/$name.png"
}

capture menu "メニュー" --menu-window
capture general "ホストアクセス制御" --settings --tab 0
capture networks "ホストアクセス制御" --settings --tab 1
capture rules "ホストアクセス制御" --settings --tab 2
capture listeners "ホストアクセス制御" --settings --tab 3
