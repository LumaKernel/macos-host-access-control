# HostAccessControl

信頼できないネットワーク（フリー Wi-Fi など）にいるあいだ、Mac への外からの TCP 接続を自動で遮断するメニューバーアプリ。

`vite --host`、`next dev`、`npx serve`、`docker run -p 3000:3000` などは全インターフェースで待ち受けるので、同じ LAN にいる誰からでも接続できてしまう。dev server に脆弱性があれば、そのままファイルを読まれたりコードを実行されたりする。macOS のアプリ単位のファイアウォールは、署名付きの node などを自動で許可するので防げない。このアプリは macOS 標準の通信遮断機能（Packet Filter）を使い、通信がプロセスに届く前の段階で止めるので、どのプロセスが待ち受けていても効く。

## 構成

| 部品 | 役割 |
| --- | --- |
| `hacd` | root で動く LaunchDaemon。ネットワークの変化を監視し、判定して Packet Filter にこのアプリ専用のルール（`com.apple/300.HostAccessControl`）を入れる。設定もここで持つ。アプリを終了しても保護は続く |
| `HostAccessControl.app` | メニューバーアプリ。状態表示、モード切替、Wi-Fi 一覧から信頼ネットワークを選ぶ、一時開放、待ち受けポート一覧 |
| `hac` | CLI（`hac open 10m --port 5173` など） |
| `HACCore` | 判定・遮断ルール生成・コマンド出力の解析（純粋関数、テスト対象） |

macOS の遮断設定ファイル `/etc/pf.conf` は書き換えない。標準の設定にある追加ルールの読み込み口（`anchor "com.apple/*"`）の下に入れている。

## モード

- **信頼ネットワーク以外を遮断**: 信頼済みのネットワークならすぐ開放。それ以外では遮断する
- **遮断して猶予後に開放**: どこでも接続直後は遮断する。信頼済みなら猶予時間（既定 30 秒）のあとに開放する。猶予中は通知やメニューからキャンセルできる。信頼済みのネットワークになりすまされた場合に気づいて止めるため
- **常に遮断**: 一時開放したときだけ開く
- **無効**: ルールを外す

## 信頼ネットワークの照合

- **SSID + ゲートウェイ MAC**（既定）: 同じ SSID の偽アクセスポイントでは一致しない。Wi-Fi 一覧から追加したときは、初めて接続したときのゲートウェイ MAC を記録する
- **SSID のみ**
- **ゲートウェイ MAC のみ**: 有線 LAN 向け

SSID の取得には位置情報の権限が必要（macOS 14 以降）。SSID が読めないときは一致しないものとして扱い、遮断のままにする。

## 遮断の中身

- TCP は外から来た新規接続の最初のパケットだけを落とす。自分から外へ出た通信の応答には影響しない
- `lo0` と、常に通すインターフェース（既定 `utun` = Tailscale などの VPN）は通す
- 信頼ネットワークで開けるのは、そのネットワークにつながっている主インターフェースだけ
- 任意で、UDP の着信遮断（DHCP は常に許可、AirDrop などの機器検出は選べる）と ping への無応答
- 遮断中でも常に許可するポート（送信元アドレスの範囲で絞れる）と、時間限定の一時開放（全体またはポート指定）
- 他のプロセスが遮断設定を読み直してアンカーが消えたときは、10 秒ごとの検査で入れ直す
- デーモンが止まってもルールは残る（fail-closed）。外すのはアンインストールのとき

## ビルドとインストール

```sh
./scripts/build-app.sh                                   # build/HostAccessControl.app
sudo ./scripts/install-helper.sh build/HostAccessControl.app
open build/HostAccessControl.app
```

アプリの「権限・ヘルパー」タブからもインストールできる（管理者パスワードを求められる）。削除は `sudo ./scripts/uninstall-helper.sh`。

## root なしでの動作確認

```sh
swift test
swift build
.build/debug/hacd --dry-run --socket /tmp/hacd.sock --state-dir /tmp/hacd-state &
.build/debug/hac --socket /tmp/hacd.sock status
open -n --env HAC_SOCKET=/tmp/hacd.sock build/HostAccessControl.app --args --settings
```

dry-run（動作確認モード）では実際には遮断せず、生成したルールを `hac rules` で見られる。

## リリース

`VERSION`（整数）を +1 して main に push すると、GitHub Actions がテスト・ビルドして `v{n}.0.0` のリリースに zip を添付する。

リリースの zip はアドホック署名で、Apple の公証を通していない。ダウンロードしたアプリは初回起動で止められるので、展開後に次を実行してから開く。

```sh
xattr -dr com.apple.quarantine HostAccessControl.app
```
