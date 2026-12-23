import Foundation

/// hac CLI の引数解析とヘルプ。副作用なしの純粋関数だけで書き、CLITests で検査する。
///
/// コマンドを追加するときは次を一緒に更新すること（どれも網羅性チェックでコンパイルエラーになる）:
/// - CLICommand（ケース）と CLICommand.spec（説明・引数・オプション）
/// - CLI.build（引数から CLIAction を組み立てる）
/// - Sources/hac/main.swift の run（CLIAction を実行する）
/// - CLITests と README の「コマンドライン」節
public enum CLICommand: String, CaseIterable, Sendable {
    case status, open, close, cancel, mode, trust, listeners, rules, log, gui, help, version
}

/// メニューバーアプリを外から操作するための識別子。Resources/Info.plist の CFBundleIdentifier と揃える（AppIdentityTests が検査する）。
public enum AppIdentity {
    public static let bundleID = "com.lumakernel.HostAccessControl"
    /// 起動済みのアプリに設定ウィンドウを開かせる分散通知。
    public static let openSettingsNotification = "com.lumakernel.HostAccessControl.openSettings"
    /// 起動時に設定ウィンドウを開かせる起動引数。
    public static let settingsArgument = "--settings"
    /// アプリと CLI が共通で読む、ソケットの場所を上書きする環境変数。
    public static let socketEnvironment = "HAC_SOCKET"
}

public enum CLIAction: Equatable, Sendable {
    /// nil なら全体のヘルプ。
    case help(CLICommand?)
    case version
    case status(json: Bool)
    case open(GrantRequest)
    case close
    case cancel
    case showMode
    case setMode(ProtectionMode)
    case trust(name: String, match: TrustMatch)
    case listeners
    case rules
    case log
    case gui(openSettings: Bool)
}

public struct CLIInvocation: Equatable, Sendable {
    /// --socket の値。nil なら環境変数か既定値を使う（解決は呼び出し側）。
    public var socketPath: String?
    public var action: CLIAction

    public init(socketPath: String?, action: CLIAction) {
        self.socketPath = socketPath
        self.action = action
    }
}

/// 使い方の誤り。終了コード 2 で、command があればそのコマンドのヘルプへ案内する。
public struct CLIUsageError: Error, Equatable, Sendable {
    public var message: String
    public var command: CLICommand?

    public init(_ message: String, command: CLICommand?) {
        self.message = message
        self.command = command
    }
}

public enum CLIExitCode {
    public static let success: Int32 = 0
    /// デーモンとの通信失敗やデーモンが拒否したときなど。
    public static let failure: Int32 = 1
    public static let usage: Int32 = 2
}

// MARK: - コマンドの仕様

public struct CLIOptionSpec: Sendable, Equatable {
    public let name: String
    /// 値を取るオプションなら値の名前（ヘルプ表示用）。nil ならフラグ。
    public let valueName: String?
    public let summary: String
}

public struct CLIArgumentSpec: Sendable, Equatable {
    public let name: String
    public let summary: String
}

public struct CLICommandSpec: Sendable {
    public let summary: String
    public let arguments: [CLIArgumentSpec]
    public let options: [CLIOptionSpec]
    public let detail: String?
    public let examples: [String]
}

extension ProtectionMode {
    /// CLI で使う短い名前。
    public var cliName: String {
        switch self {
        case .trustedNetworks: return "trusted"
        case .delayedTrust: return "delayed"
        case .alwaysBlock: return "always"
        case .disabled: return "off"
        }
    }

    /// 短い名前か、設定ファイル上の名前（rawValue）を受け付ける。
    public static func parseCLI(_ text: String) -> ProtectionMode? {
        allCases.first { $0.cliName == text || $0.rawValue == text }
    }
}

extension CLICommand {
    public var spec: CLICommandSpec {
        switch self {
        case .status:
            return CLICommandSpec(
                summary: "現在の状態を表示する",
                arguments: [],
                options: [CLIOptionSpec(name: "--json", valueName: nil, summary: "デーモンが返す状態をすべて JSON で出力する")],
                detail: nil,
                examples: ["hac status", "hac status --json | jq .posture"]
            )
        case .open:
            return CLICommandSpec(
                summary: "時間を限って外からの接続を開ける",
                arguments: [CLIArgumentSpec(name: "時間", summary: "30s / 10m / 1h の形式。単位を省くと分。最大 24h（既定 10m）")],
                options: [
                    CLIOptionSpec(name: "--port", valueName: "ポート", summary: "指定したポートだけ開ける。5173 / 3000-3010 / 80,443"),
                    CLIOptionSpec(name: "--udp", valueName: nil, summary: "--port と一緒に使い、TCP ではなく UDP を開ける"),
                ],
                detail: "--port を付けなければ、すべての着信を開けます。",
                examples: ["hac open", "hac open 10m --port 5173", "hac open 1h", "hac open 5m --port 5353 --udp"]
            )
        case .close:
            return CLICommandSpec(summary: "一時開放をすべて取り消す", arguments: [], options: [], detail: nil, examples: ["hac close"])
        case .cancel:
            return CLICommandSpec(
                summary: "猶予後の開放を取り消す（このネットワークにいる間は遮断を続ける）",
                arguments: [], options: [],
                detail: "モードが delayed のときだけ意味があります。",
                examples: ["hac cancel"]
            )
        case .mode:
            let lines = ProtectionMode.allCases.map { "  \($0.cliName.padding(toLength: 9, withPad: " ", startingAt: 0))\(Describe.mode($0))" }
            return CLICommandSpec(
                summary: "モードを表示・変更する",
                arguments: [CLIArgumentSpec(name: "モード", summary: ProtectionMode.allCases.map(\.cliName).joined(separator: " | ") + "（省略すると今のモードを表示）")],
                options: [],
                detail: "モード:\n" + lines.joined(separator: "\n"),
                examples: ["hac mode", "hac mode delayed"]
            )
        case .trust:
            return CLICommandSpec(
                summary: "今のネットワークを信頼済みに追加する",
                arguments: [CLIArgumentSpec(name: "名前", summary: "表示用の名前。空白を含むなら \"\" で囲む（省略すると SSID など）")],
                options: [
                    CLIOptionSpec(name: "--ssid-only", valueName: nil, summary: "SSID だけで照合する（同じ名前の偽アクセスポイントでも開く）"),
                    CLIOptionSpec(name: "--gateway-only", valueName: nil, summary: "ゲートウェイの MAC アドレスだけで照合する（有線 LAN 向け）"),
                ],
                detail: "既定では SSID とゲートウェイの MAC アドレスの両方で照合します。",
                examples: ["hac trust", "hac trust \"自宅\"", "hac trust \"オフィス有線\" --gateway-only"]
            )
        case .listeners:
            return CLICommandSpec(
                summary: "待ち受けているプロセスを一覧する",
                arguments: [], options: [],
                detail: "先頭の印: !! 外から届く開発サーバーらしきもの / ! 外から届く / 空白 手元だけ",
                examples: ["hac listeners"]
            )
        case .rules:
            return CLICommandSpec(summary: "適用中の遮断ルールを表示する", arguments: [], options: [], detail: nil, examples: ["hac rules"])
        case .log:
            return CLICommandSpec(summary: "最近のイベントを表示する", arguments: [], options: [], detail: nil, examples: ["hac log"])
        case .gui:
            return CLICommandSpec(
                summary: "メニューバーアプリを起動し、設定ウィンドウを開く",
                arguments: [],
                options: [CLIOptionSpec(name: "--no-window", valueName: nil, summary: "起動だけして、設定ウィンドウは開かない")],
                detail: "起動済みなら、そのアプリに設定ウィンドウを開かせます。",
                examples: ["hac gui", "hac gui --no-window"]
            )
        case .help:
            return CLICommandSpec(
                summary: "ヘルプを表示する",
                arguments: [CLIArgumentSpec(name: "コマンド", summary: "このコマンドの説明を表示する（省略すると全体）")],
                options: [], detail: nil,
                examples: ["hac help", "hac help open"]
            )
        case .version:
            return CLICommandSpec(
                summary: "バージョンを表示する",
                arguments: [], options: [],
                detail: "hac のバージョンに加え、デーモン（hacd）に接続できればそのバージョンも表示し、食い違っていれば知らせる。",
                examples: ["hac version", "hac -v"]
            )
        }
    }
}

// MARK: - 解析

public enum CLI {
    static let socketOption = CLIOptionSpec(name: "--socket", valueName: "パス", summary: "hacd のソケット（既定: 環境変数 \(AppIdentity.socketEnvironment)、なければ \(IPCPaths.defaultSocket)）")
    static let helpOption = CLIOptionSpec(name: "-h, --help", valueName: nil, summary: "ヘルプを表示する")
    static let versionOption = CLIOptionSpec(name: "-v, --version", valueName: nil, summary: "バージョンを表示する")

    /// コマンドごとに集めた引数。
    struct Collected {
        var flags: Set<String> = []
        var options: [String: String] = [:]
        var positionals: [String] = []
    }

    public static func parse(_ args: [String]) -> Result<CLIInvocation, CLIUsageError> {
        var socket: String?
        var wantsHelp = false
        var wantsVersion = false
        var command: CLICommand?
        var collected = Collected()
        var endOfOptions = false
        var i = 0

        while i < args.count {
            let token = args[i]
            i += 1
            if !endOfOptions, token == "--" {
                endOfOptions = true
                continue
            }
            guard !endOfOptions, token.count > 1, token.hasPrefix("-") else {
                // 位置引数。最初のものがコマンド。
                if command == nil {
                    guard let c = CLICommand(rawValue: token) else { return .failure(unknownCommand(token)) }
                    command = c
                } else {
                    collected.positionals.append(token)
                }
                continue
            }

            let (name, inlineValue): (String, String?) = {
                guard token.hasPrefix("--"), let eq = token.firstIndex(of: "=") else { return (token, nil) }
                return (String(token[..<eq]), String(token[token.index(after: eq)...]))
            }()

            switch name {
            case "-h", "--help":
                if inlineValue != nil { return .failure(CLIUsageError("\(name) は値を取りません", command: command)) }
                wantsHelp = true
                continue
            case "-v", "--version":
                if inlineValue != nil { return .failure(CLIUsageError("\(name) は値を取りません", command: command)) }
                wantsVersion = true
                continue
            default:
                break
            }

            let specs = [socketOption] + (command?.spec.options ?? [])
            guard let spec = specs.first(where: { $0.name == name }) else {
                let message = command.map { "\($0.rawValue) には \(name) というオプションはありません" } ?? "不明なオプション: \(name)"
                return .failure(CLIUsageError(message, command: command))
            }
            if spec.valueName == nil {
                if inlineValue != nil { return .failure(CLIUsageError("\(name) は値を取りません", command: command)) }
                if collected.flags.contains(name) { return .failure(CLIUsageError("\(name) が 2 回指定されています", command: command)) }
                collected.flags.insert(name)
                continue
            }
            let value: String
            if let inlineValue {
                value = inlineValue
            } else if i < args.count {
                value = args[i]
                i += 1
            } else {
                return .failure(CLIUsageError("\(name) に値（\(spec.valueName ?? "")）を指定してください", command: command))
            }
            if spec.name == socketOption.name {
                if socket != nil { return .failure(CLIUsageError("\(name) が 2 回指定されています", command: command)) }
                guard !value.isEmpty else { return .failure(CLIUsageError("\(name) の値が空です", command: command)) }
                socket = value
            } else {
                if collected.options[name] != nil { return .failure(CLIUsageError("\(name) が 2 回指定されています", command: command)) }
                collected.options[name] = value
            }
        }

        // --help はどこに書いても、そのときのコマンドのヘルプを出す（hac open --help / hac --help open）。
        if wantsHelp { return .success(CLIInvocation(socketPath: socket, action: .help(command))) }
        if wantsVersion { return .success(CLIInvocation(socketPath: socket, action: .version)) }
        guard let command else { return .success(CLIInvocation(socketPath: socket, action: .help(nil))) }

        let maxPositionals = command.spec.arguments.count
        if collected.positionals.count > maxPositionals {
            let extra = collected.positionals.dropFirst(maxPositionals).joined(separator: " ")
            let hint = command == .trust ? "（名前に空白を含むなら \"\" で囲んでください）" : ""
            return .failure(CLIUsageError("余分な引数があります: \(extra)\(hint)", command: command))
        }
        return build(command, collected).map { CLIInvocation(socketPath: socket, action: $0) }
    }

    static func build(_ command: CLICommand, _ c: Collected) -> Result<CLIAction, CLIUsageError> {
        func fail(_ message: String) -> Result<CLIAction, CLIUsageError> { .failure(CLIUsageError(message, command: command)) }
        let first = c.positionals.first
        switch command {
        case .status:
            return .success(.status(json: c.flags.contains("--json")))
        case .open:
            let durationText = first ?? "10m"
            guard let seconds = Parsers.duration(durationText) else {
                return fail("時間を解釈できません: \(durationText)（30s / 10m / 1h の形式、最大 24h）")
            }
            let proto: IPProto = c.flags.contains("--udp") ? .udp : .tcp
            guard let portText = c.options["--port"] else {
                if proto == .udp { return fail("--udp は --port と一緒に指定してください") }
                return .success(.open(GrantRequest(scope: .all, seconds: seconds)))
            }
            guard let ports = PortRange.parseList(portText) else {
                return fail("ポートを解釈できません: \(portText)（5173 / 3000-3010 / 80,443 の形式、1〜65535）")
            }
            return .success(.open(GrantRequest(scope: .ports(proto, ports), seconds: seconds)))
        case .close:
            return .success(.close)
        case .cancel:
            return .success(.cancel)
        case .mode:
            guard let first else { return .success(.showMode) }
            guard let mode = ProtectionMode.parseCLI(first) else {
                return fail("不明なモード: \(first)（\(ProtectionMode.allCases.map(\.cliName).joined(separator: " | "))）")
            }
            return .success(.setMode(mode))
        case .trust:
            let ssidOnly = c.flags.contains("--ssid-only")
            let gatewayOnly = c.flags.contains("--gateway-only")
            if ssidOnly && gatewayOnly { return fail("--ssid-only と --gateway-only は同時に指定できません") }
            let match: TrustMatch = ssidOnly ? .ssidOnly : (gatewayOnly ? .gatewayOnly : .ssidAndGateway)
            return .success(.trust(name: first ?? "", match: match))
        case .listeners:
            return .success(.listeners)
        case .rules:
            return .success(.rules)
        case .log:
            return .success(.log)
        case .gui:
            return .success(.gui(openSettings: !c.flags.contains("--no-window")))
        case .help:
            guard let first else { return .success(.help(nil)) }
            guard let topic = CLICommand(rawValue: first) else { return .failure(unknownCommand(first)) }
            return .success(.help(topic))
        case .version:
            return .success(.version)
        }
    }

    static func unknownCommand(_ text: String) -> CLIUsageError {
        let suggestion = CLICommand.allCases
            .map { ($0, editDistance($0.rawValue, text)) }
            .filter { $0.1 <= 2 }
            .min { $0.1 < $1.1 }
            .map { "（もしかして: \($0.0.rawValue)）" } ?? ""
        return CLIUsageError("不明なコマンド: \(text)\(suggestion)", command: nil)
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        let initial = Array(0...b.count)
        return a.enumerated().reduce(initial) { prev, item in
            let (i, ca) = item
            return b.enumerated().reduce(into: [i + 1]) { row, pair in
                let (j, cb) = pair
                row.append(Swift.min(prev[j + 1] + 1, row[j] + 1, prev[j] + (ca == cb ? 0 : 1)))
            }
        }.last ?? 0
    }

    // MARK: - ヘルプ

    public static func help(_ command: CLICommand?) -> String {
        guard let command else { return globalHelp() }
        let spec = command.spec
        let usageParts = ["hac \(command.rawValue)"]
            + spec.arguments.map { "[\($0.name)]" }
            + spec.options.map { option in option.valueName.map { "[\(option.name) \($0)]" } ?? "[\(option.name)]" }
        var sections = ["hac \(command.rawValue) — \(spec.summary)", "使い方: " + usageParts.joined(separator: " ")]
        if let detail = spec.detail { sections.append(detail) }
        if !spec.arguments.isEmpty {
            sections.append("引数:\n" + table(spec.arguments.map { ($0.name, $0.summary) }))
        }
        sections.append("オプション:\n" + table((spec.options + [socketOption, helpOption]).map(optionRow)))
        sections.append("例:\n" + spec.examples.map { "  \($0)" }.joined(separator: "\n"))
        return sections.joined(separator: "\n\n")
    }

    static func globalHelp() -> String {
        [
            "hac — HostAccessControl のコマンドライン操作（\(HACVersion.semver)）",
            "使い方: hac [--socket パス] <コマンド> [引数]",
            "コマンド:\n" + table(CLICommand.allCases.map { ($0.rawValue, $0.spec.summary) }),
            "オプション:\n" + table([socketOption, helpOption, versionOption].map(optionRow)),
            "コマンドごとの説明は hac help <コマンド> か hac <コマンド> --help で表示します。\n終了コード: 0 成功 / 1 実行時のエラー / 2 使い方の誤り",
        ].joined(separator: "\n\n")
    }

    static func optionRow(_ option: CLIOptionSpec) -> (String, String) {
        (option.valueName.map { "\(option.name) \($0)" } ?? option.name, option.summary)
    }

    /// 2 列の表。左列の幅は表示幅（全角は 2）で揃える。
    static func table(_ rows: [(String, String)]) -> String {
        let width = rows.map { displayWidth($0.0) }.max() ?? 0
        return rows.map { left, right in
            "  " + left + String(repeating: " ", count: width - displayWidth(left) + 2) + right
        }.joined(separator: "\n")
    }

    static func displayWidth(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
    }
}
