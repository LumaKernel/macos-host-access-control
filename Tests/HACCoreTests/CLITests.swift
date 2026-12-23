import Foundation
import Testing
@testable import HACCore

@Suite("CLI の引数解析")
struct CLITests {
    func parse(_ line: String) -> Result<CLIInvocation, CLIUsageError> {
        CLI.parse(line.split(separator: " ").map(String.init))
    }

    func action(_ line: String) -> CLIAction? {
        try? parse(line).get().action
    }

    func error(_ line: String) -> CLIUsageError? {
        guard case .failure(let e) = parse(line) else { return nil }
        return e
    }

    @Test("引数なしは全体のヘルプ")
    func noArgs() {
        #expect(CLI.parse([]) == .success(CLIInvocation(socketPath: nil, action: .help(nil))))
    }

    @Test("help サブコマンドと --help / -h はどこに書いても同じ")
    func helpForms() {
        #expect(action("help") == .help(nil))
        #expect(action("--help") == .help(nil))
        #expect(action("-h") == .help(nil))
        #expect(action("help open") == .help(.open))
        #expect(action("open --help") == .help(.open))
        #expect(action("--help open") == .help(.open))
        #expect(action("open 10m --port 5173 -h") == .help(.open))
        // --help があれば、他の誤りより先にヘルプを出す
        #expect(action("open zzz --help") == .help(.open))
    }

    @Test("バージョン")
    func version() {
        #expect(action("version") == .version)
        #expect(action("--version") == .version)
        #expect(action("-v") == .version)
        #expect(action("status -v") == .version)
    }

    @Test("--socket はコマンドの前後どちらでも、= 形式でも書ける")
    func socket() {
        #expect(parse("--socket /tmp/a.sock status") == .success(CLIInvocation(socketPath: "/tmp/a.sock", action: .status(json: false))))
        #expect(parse("status --socket=/tmp/a.sock") == .success(CLIInvocation(socketPath: "/tmp/a.sock", action: .status(json: false))))
    }

    @Test("open: 既定は全開放 10 分、ポートと UDP を指定できる")
    func open() {
        #expect(action("open") == .open(GrantRequest(scope: .all, seconds: 600)))
        #expect(action("open 1h") == .open(GrantRequest(scope: .all, seconds: 3600)))
        #expect(action("open 30s --port 5173") == .open(GrantRequest(scope: .ports(.tcp, [PortRange(5173)]), seconds: 30)))
        #expect(action("open --port=80,3000-3010 --udp 5m") == .open(GrantRequest(scope: .ports(.udp, [PortRange(80), PortRange(3000, 3010)]), seconds: 300)))
    }

    @Test("mode: 引数なしは表示、短い名前と設定ファイル上の名前を受け付ける")
    func mode() {
        #expect(action("mode") == .showMode)
        #expect(action("mode delayed") == .setMode(.delayedTrust))
        #expect(action("mode alwaysBlock") == .setMode(.alwaysBlock))
        #expect(ProtectionMode.allCases.allSatisfy { ProtectionMode.parseCLI($0.cliName) == $0 })
    }

    @Test("trust: 照合方法と名前、-- のあとは - で始まる名前も使える")
    func trust() {
        #expect(action("trust") == .trust(name: "", match: .ssidAndGateway))
        #expect(action("trust 自宅 --ssid-only") == .trust(name: "自宅", match: .ssidOnly))
        #expect(action("trust --gateway-only -- -有線-") == .trust(name: "-有線-", match: .gatewayOnly))
    }

    @Test("その他のコマンド")
    func others() {
        #expect(action("status --json") == .status(json: true))
        #expect(action("close") == .close)
        #expect(action("cancel") == .cancel)
        #expect(action("listeners") == .listeners)
        #expect(action("rules") == .rules)
        #expect(action("log") == .log)
        #expect(action("gui") == .gui(openSettings: true))
        #expect(action("gui --no-window") == .gui(openSettings: false))
    }

    @Test("使い方の誤り: メッセージと案内先のコマンド")
    func usageErrors() {
        let cases: [(String, CLIUsageError)] = [
            ("stauts", CLIUsageError("不明なコマンド: stauts（もしかして: status）", command: nil)),
            ("frobnicate", CLIUsageError("不明なコマンド: frobnicate", command: nil)),
            ("help frobnicate", CLIUsageError("不明なコマンド: frobnicate", command: nil)),
            ("--verbose status", CLIUsageError("不明なオプション: --verbose", command: nil)),
            ("status --port 1", CLIUsageError("status には --port というオプションはありません", command: .status)),
            ("open --port", CLIUsageError("--port に値（ポート）を指定してください", command: .open)),
            ("--socket", CLIUsageError("--socket に値（パス）を指定してください", command: nil)),
            ("status --socket=", CLIUsageError("--socket の値が空です", command: .status)),
            ("open --port 1 --port 2", CLIUsageError("--port が 2 回指定されています", command: .open)),
            ("open --udp --udp --port 1", CLIUsageError("--udp が 2 回指定されています", command: .open)),
            ("status --json=yes", CLIUsageError("--json は値を取りません", command: .status)),
            ("open abc", CLIUsageError("時間を解釈できません: abc（30s / 10m / 1h の形式、最大 24h）", command: .open)),
            ("open 25h", CLIUsageError("時間を解釈できません: 25h（30s / 10m / 1h の形式、最大 24h）", command: .open)),
            ("open 0m", CLIUsageError("時間を解釈できません: 0m（30s / 10m / 1h の形式、最大 24h）", command: .open)),
            ("open 10m 20m", CLIUsageError("余分な引数があります: 20m", command: .open)),
            ("open --port 70000", CLIUsageError("ポートを解釈できません: 70000（5173 / 3000-3010 / 80,443 の形式、1〜65535）", command: .open)),
            ("open --port 10-5", CLIUsageError("ポートを解釈できません: 10-5（5173 / 3000-3010 / 80,443 の形式、1〜65535）", command: .open)),
            ("open --udp", CLIUsageError("--udp は --port と一緒に指定してください", command: .open)),
            ("mode fast", CLIUsageError("不明なモード: fast（trusted | delayed | always | off）", command: .mode)),
            ("trust --ssid-only --gateway-only", CLIUsageError("--ssid-only と --gateway-only は同時に指定できません", command: .trust)),
            ("trust 自宅 Wi-Fi", CLIUsageError("余分な引数があります: Wi-Fi（名前に空白を含むなら \"\" で囲んでください）", command: .trust)),
            ("close now", CLIUsageError("余分な引数があります: now", command: .close)),
            ("help open close", CLIUsageError("余分な引数があります: close", command: .help)),
        ]
        for (line, expected) in cases {
            #expect(error(line) == expected, "\(line)")
        }
    }

    @Test("ヘルプ: 全コマンドが一覧に載り、各コマンドのヘルプに使い方と例がある")
    func helpText() {
        let global = CLI.help(nil)
        #expect(global.hasPrefix("hac — HostAccessControl のコマンドライン操作（\(HACVersion.semver)）"))
        for command in CLICommand.allCases {
            #expect(global.contains("  \(command.rawValue) "), "\(command)")
            let text = CLI.help(command)
            #expect(text.contains("使い方: hac \(command.rawValue)"), "\(command)")
            #expect(text.contains("-h, --help"), "\(command)")
            #expect(!command.spec.examples.isEmpty, "\(command)")
            // 例はそのまま解析でき、誤りにならない（ヘルプと実装のずれを防ぐ）
            for example in command.spec.examples where !example.contains("|") && !example.contains("\"") {
                #expect(action(String(example.dropFirst("hac ".count))) != nil, "\(example)")
            }
        }
    }

    @Test("ヘルプ: open の全文")
    func openHelp() {
        #expect(CLI.help(.open) == """
        hac open — 時間を限って外からの接続を開ける

        使い方: hac open [時間] [--port ポート] [--udp]

        --port を付けなければ、すべての着信を開けます。

        引数:
          時間  30s / 10m / 1h の形式。単位を省くと分。最大 24h（既定 10m）

        オプション:
          --port ポート  指定したポートだけ開ける。5173 / 3000-3010 / 80,443
          --udp          --port と一緒に使い、TCP ではなく UDP を開ける
          --socket パス  hacd のソケット（既定: 環境変数 HAC_SOCKET、なければ /var/run/com.lumakernel.hacd.sock）
          -h, --help     ヘルプを表示する

        例:
          hac open
          hac open 10m --port 5173
          hac open 1h
          hac open 5m --port 5353 --udp
        """)
    }

    @Test("編集距離")
    func editDistance() {
        #expect(CLI.editDistance("status", "stauts") == 2)
        #expect(CLI.editDistance("log", "log") == 0)
        #expect(CLI.editDistance("", "abc") == 3)
    }
}

@Suite("アプリの識別子")
struct AppIdentityTests {
    @Test("AppIdentity.bundleID は Resources/Info.plist の CFBundleIdentifier と一致する")
    func matchesInfoPlist() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dict = try #require(plist as? [String: Any])
        #expect(dict["CFBundleIdentifier"] as? String == AppIdentity.bundleID)
    }
}
