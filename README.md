<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="">

# HostAccessControl

**知らない Wi-Fi では、Mac の扉を閉めておく。**

信頼できないネットワークにいるあいだ、外から Mac への新しい接続を自動で遮断するメニューバーアプリ。

[![最新リリース](https://img.shields.io/github/v/release/LumaKernel/macos-host-access-control?label=%E6%9C%80%E6%96%B0%E3%83%AA%E3%83%AA%E3%83%BC%E3%82%B9)](https://github.com/LumaKernel/macos-host-access-control/releases/latest)
[![release](https://github.com/LumaKernel/macos-host-access-control/actions/workflows/release.yml/badge.svg)](https://github.com/LumaKernel/macos-host-access-control/actions/workflows/release.yml)
![macOS 14 以降](https://img.shields.io/badge/macOS-14%20%E4%BB%A5%E9%99%8D-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)

</div>

---

<p align="center">
  <img src="docs/screenshots/menu.png" width="300" alt="メニューバーのメニュー。カフェの Wi-Fi で遮断中、5173 番ポートだけ一時開放している">
  &nbsp;
  <img src="docs/screenshots/networks.png" width="520" alt="信頼ネットワークの設定。Wi-Fi 一覧から選んで信頼できる">
</p>

<p align="center"><sub>画面はデモ用の架空のデータです。</sub></p>

## なぜ必要か

開発サーバーの多くは、書き方しだいで（ものによっては何も指定しなくても）すべてのネットワークインターフェースで待ち受けます。そうなると、カフェや空港の Wi-Fi では、同じネットワークにいる誰からでも接続できてしまいます。開発サーバーに脆弱性があれば、ファイルを読まれたりコードを実行されたりします。

| ツール | 何も指定しないとき | 外から届く書き方 | 手元だけに絞る書き方 |
| --- | --- | --- | --- |
| [Vite](https://vite.dev/config/server-options#server-host) | `localhost` のみ | `vite --host`<br>`vite dev --host`<br>`vite preview --host` | 既定のまま（`--host` を付けない） |
| [Next.js](https://nextjs.org/docs/app/api-reference/cli/next) | ⚠️ **全インターフェース**（`0.0.0.0`） | `next dev`<br>`next start` | `next dev -H 127.0.0.1` |
| [serve](https://github.com/vercel/serve) | ⚠️ **全インターフェース**（`0.0.0.0:3000`） | `npx serve` | `npx serve -l tcp://127.0.0.1:3000` |
| [Docker](https://docs.docker.com/engine/network/port-publishing/) | ⚠️ **全インターフェース**（`0.0.0.0` と `[::]`） | `docker run -p 3000:3000 …` | `docker run -p 127.0.0.1:3000:3000 …` |
| [Zenn CLI](https://github.com/zenn-dev/zenn-editor/blob/main/packages/zenn-cli/src/server/commands/preview.ts) | `127.0.0.1` のみ | `npx zenn preview --host 0.0.0.0` | 既定のまま（`--host` を付けない） |

`next dev`、`npx serve`、`docker run -p` は、何も付けなくても外から届きます。手元だけに絞る書き方を毎回守れれば安全ですが、スマートフォンで表示を確かめるために一時的に開けたまま忘れる、チームの `package.json` に `--host` が書いてある、といったことは起きます。

macOS に付いているアプリ単位のファイアウォールは、署名付きの `node` などを自動で許可するので、これを防げません。

HostAccessControl は macOS 標準の通信遮断機能（Packet Filter）を使い、通信がプロセスに届く前に止めます。どのプロセスが待ち受けていても効きます。

## しくみ

```mermaid
flowchart LR
    A[ネットワークが変わる] --> B{信頼済みの<br>ネットワーク？}
    B -- はい --> C[開放]
    B -- いいえ --> D[外からの新しい接続を遮断]
    D -. 必要なときだけ .-> E[時間やポートを限って一時開放]
```

- 自分から外へ出る通信と、その応答は止めません。ブラウザも `git push` もそのまま使えます
- Tailscale などの VPN（`utun` で始まるインターフェース）は遮断の対象外です
- 遮断ルールを管理する常駐プログラムが止まっても、ルールは残ります。止まった拍子に無防備になることはありません
- スリープする直前と、ネットワークが変わった気配（リンクが切れた、アクセスポイントやルーターが変わった）があった瞬間に、いったん遮断します。調べ直して信頼済みと確かめてから開けます

## できること

| | |
| --- | --- |
| 🛡️ **4 つのモード** | 信頼ネットワーク以外を遮断 / 遮断して猶予後に開放 / 常に遮断 / 無効 |
| 📶 **Wi-Fi 一覧から信頼** | 周囲の Wi-Fi と過去に接続した Wi-Fi から選ぶだけ |
| 🔍 **なりすまし対策** | Wi-Fi の名前（SSID）に加え、ルーターの機器番号（MAC アドレス）も照合。同じ名前の偽アクセスポイントでは開放しない |
| ⏱️ **一時開放** | 「10 分だけ」「5173 番ポートだけ」のように時間やポートを限って開ける。開けたネットワークを離れると取り消される |
| 📌 **常に許可するポート** | 送信元のアドレス範囲で絞って、遮断中も特定のポートを通す |
| 👀 **待ち受けの見える化** | 外から届く状態で待ち受けているプロセスを一覧し、開発サーバーらしきものは通知 |
| 🔧 **自己修復** | 他のプログラムが遮断設定を読み直してルールが消えても、10 秒以内に入れ直す |
| ⌨️ **コマンドライン操作** | `hac open 10m --port 5173` のように端末からも操作できる |

### モード

| モード | 信頼済みのネットワーク | それ以外 |
| --- | --- | --- |
| **信頼ネットワーク以外を遮断**（既定） | すぐ開放 | 遮断 |
| **遮断して猶予後に開放** | 猶予時間（既定 30 秒）のあとに開放。猶予中は通知からキャンセルできる | 遮断 |
| **常に遮断** | 遮断 | 遮断 |
| **無効** | 何もしない | 何もしない |

「遮断して猶予後に開放」は、信頼済みのネットワークになりすまされたときに気づいて止めるためのモードです。

## インストール

1. [Releases](https://github.com/LumaKernel/macos-host-access-control/releases/latest) から zip をダウンロードして展開する
2. Apple の公証を通していないので、初回だけ次を実行してから開く

   ```sh
   xattr -dr com.apple.quarantine HostAccessControl.app
   ```

3. アプリの「権限・ヘルパー」タブから、遮断を担う常駐プログラムをインストールする（管理者パスワードを求められます）
4. Wi-Fi の名前を読むために、位置情報の利用を許可する

アプリを新しい版に入れ替えても、常駐プログラムは古いまま動き続けます。バージョンが食い違っているとメニューと通知で知らせるので、メニューの「ヘルパーを更新…」から入れ直してください。`hac status` も警告を出します。

削除するときは「権限・ヘルパー」タブか、`sudo ./scripts/uninstall-helper.sh` を使います。設定ファイルは残ります。

## コマンドライン

```sh
hac status                 # 現在の状態
hac open 10m --port 5173   # 5173 番だけ 10 分開ける
hac open 1h                # すべて 1 時間開ける
hac close                  # 一時開放をすべて取り消す
hac trust "自宅"           # 今のネットワークを信頼済みに追加
hac mode delayed           # trusted | delayed | always | off（引数なしで今のモード）
hac listeners              # 外から届く状態で待ち受けているプロセス
hac rules                  # 適用中の遮断ルール
hac gui                    # アプリを起動して設定ウィンドウを開く
hac help open              # コマンドごとの説明（hac open --help でも同じ）
hac -v                     # hac と hacd のバージョン（hac version でも同じ）
```

`hac` だけを実行すると、コマンドの一覧を表示します。終了コードは 0 が成功、1 が実行時のエラー（デーモンにつながらないなど）、2 が使い方の誤りです。

<details>
<summary><b>ほかの画面</b></summary>

| 一般 | ルール | 待ち受け |
| --- | --- | --- |
| <img src="docs/screenshots/general.png" alt="一般タブ。現在の状態とモード"> | <img src="docs/screenshots/rules.png" alt="ルールタブ。常に許可するポートと追加の遮断"> | <img src="docs/screenshots/listeners.png" alt="待ち受けタブ。外から届く状態で待ち受けているプロセス"> |

</details>

<details>
<summary><b>遮断の詳細</b></summary>

- TCP は、外から来た新しい接続の最初のパケットだけを落とします
- ループバック（`lo0`）と、常に通すインターフェース（既定 `utun`）は通します
- 信頼済みのネットワークで開放するのは、そのネットワークのサブネットから、この Mac のアドレス宛ての通信だけです（例: `192.168.1.0/24` から `192.168.1.23` 宛て）。別のネットワークに移るとアドレスが変わるので、切り替えに気づく前でもこのルールは当たらなくなります。どのネットワークでも同じになりうるリンクローカルアドレス（`fe80::`、`169.254.`）宛ては開けません
- スリープから復帰したあとは 5 秒待ってから調べ直します。調べ直すときは、ゲートウェイの MAC アドレスを ARP キャッシュから消して引き直します。前のネットワークの情報が残っていて誤って信頼済みと判定するのを防ぐためです
- 任意で、UDP の着信も遮断できます。IP アドレスの自動取得（DHCP）は常に通し、AirDrop などの機器検出を通すかは選べます
- 任意で、ping に応答しないようにできます
- ルールは、macOS 標準の設定が読み込む追加ルールの場所（`com.apple/300.HostAccessControl`）に入れます。macOS の遮断設定ファイル `/etc/pf.conf` は書き換えません
- Wi-Fi の名前が読めないときは、信頼済みと一致しないものとして遮断を続けます

</details>

<details>
<summary><b>構成</b></summary>

| 部品 | 役割 |
| --- | --- |
| `hacd` | 管理者権限で常駐し、ネットワークの変化を見て遮断ルールを入れる。設定もここで持つ。アプリを終了しても保護は続く |
| `HostAccessControl.app` | メニューバーアプリ。状態表示、モード切り替え、信頼ネットワークの管理、一時開放 |
| `hac` | コマンドラインから操作する |
| `HACCore` | 判定、ルール生成、コマンド出力の解析。副作用のない関数だけで書いていて、テストの対象 |

</details>

## 開発

```sh
swift test
./scripts/build-app.sh                                   # build/HostAccessControl.app
sudo ./scripts/install-helper.sh build/HostAccessControl.app
```

管理者権限なしで動きを確かめるには、実際には遮断しない確認用の起動方法を使います。生成したルールは `hac rules` で見られます。

```sh
swift build
.build/debug/hacd --dry-run --socket /tmp/hacd.sock --state-dir /tmp/hacd-state &
.build/debug/hac --socket /tmp/hacd.sock status
open -n --env HAC_SOCKET=/tmp/hacd.sock build/HostAccessControl.app --args --settings
```

README のスクリーンショットは `./scripts/screenshots.sh` で撮り直せます。アプリを起動引数 `--demo` 付きで起動し、`Sources/HostAccessControl/Demo.swift` の架空のデータを表示して撮るので、手元のネットワークの情報は写りません。

アイコンは `scripts/make-icon.swift` で描いていて、ビルドのたびに作り直します。図柄を変えたら `docs/icon.png` も作り直してください（`build/AppIcon.iconset/icon_128x128@2x.png` をコピー）。

### リリース

`VERSION`（整数）を 1 増やして main に push すると、GitHub Actions がテストとビルドをして、`v{n}.0.0` のリリースに zip を添付します。
