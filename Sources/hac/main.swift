import AppKit
import Foundation
import HACCore

// 引数の解析とヘルプは HACCore/CLI.swift（純粋関数・テスト対象）。ここは解析結果を実行するだけ。

func printError(_ message: String) {
    FileHandle.standardError.write(Data("hac: \(message)\n".utf8))
}

func fail(_ message: String) -> Never {
    printError(message)
    exit(CLIExitCode.failure)
}

let invocation: CLIInvocation
switch CLI.parse(Array(CommandLine.arguments.dropFirst())) {
case .success(let parsed):
    invocation = parsed
case .failure(let error):
    printError(error.message)
    let helpCommand = error.command.map { "hac \($0.rawValue) --help" } ?? "hac help"
    FileHandle.standardError.write(Data("使い方は \(helpCommand) で表示します。\n".utf8))
    exit(CLIExitCode.usage)
}

let socketPath = invocation.socketPath
    ?? ProcessInfo.processInfo.environment[AppIdentity.socketEnvironment]
    ?? IPCPaths.defaultSocket
let client = IPCClient(socketPath: socketPath)

func send(_ request: Request) -> Status {
    do {
        return try client.send(request)
    } catch IPCError.connect(let detail) {
        fail("""
        デーモン（hacd）に接続できません: \(detail)
        hacd がインストールされていないか、止まっています。hac gui で設定を開き、「権限・ヘルパー」タブを確認してください。
        """)
    } catch {
        fail("\(error)")
    }
}

func printStatus(_ s: Status) {
    if let message = HelperVersionCheck.compare(helperVersion: s.version).message(self: "hac") {
        printError("警告: \(message)")
    }
    let now = Date()
    let net = s.snapshot
    print("状態:     \(Describe.posture(s.posture, now: now))\(s.dryRun ? "  [動作確認モード]" : "")")
    print("モード:   \(Describe.mode(s.config.mode))（\(s.config.mode.cliName)）")
    print("接続先:   \(net.primaryInterface ?? "なし")\(net.isWiFi ? " (Wi-Fi)" : "")  SSID: \(net.ssid ?? "不明")（\(net.ssidSource.rawValue)）")
    print("ゲートウェイ: \(net.gatewayIP ?? "-")  MAC: \(net.gatewayMAC ?? "-")")
    if !s.grants.isEmpty {
        print("一時開放: \(s.grants.map { Describe.grant($0, now: now) }.joined(separator: " / "))")
    }
    print("遮断機能: \(s.pf.enabled ? "動作中" : "停止中")  ルール: \(s.pf.anchorLoaded ? "反映済み" : "未反映")  遮断した通信: \(s.pf.blockedPackets) 件")
    if let error = s.pf.lastError { print("エラー:   \(error)") }
    let exposed = s.listeners.filter(\.isExposed)
    if !exposed.isEmpty {
        print("外向きの待ち受け: \(exposed.map { "\($0.command):\($0.port)" }.joined(separator: ", "))")
    }
}

// MARK: - GUI

/// hac がアプリのバンドル内（Contents/MacOS/hac）から動いていればそのアプリ、そうでなければ LaunchServices に登録されたアプリ。
func findApp() -> URL? {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let enclosing = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    if enclosing.pathExtension == "app", Bundle(url: enclosing)?.bundleIdentifier == AppIdentity.bundleID {
        return enclosing
    }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppIdentity.bundleID)
}

func openGUI(openSettings: Bool) {
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleID).first {
        if openSettings {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name(AppIdentity.openSettingsNotification), object: nil, userInfo: nil, deliverImmediately: true
            )
        }
        print("起動済みのアプリ（pid \(running.processIdentifier)）\(openSettings ? "で設定ウィンドウを開きました" : "があります")")
        return
    }
    guard let appURL = findApp() else {
        fail("アプリ（\(AppIdentity.bundleID)）が見つかりません。HostAccessControl.app を /Applications などに置いてください。")
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.arguments = openSettings ? [AppIdentity.settingsArgument] : []
    if invocation.socketPath != nil {
        configuration.environment = [AppIdentity.socketEnvironment: socketPath]
    }
    let done = DispatchSemaphore(value: 0)
    var launchError: Error?
    NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
        launchError = error
        done.signal()
    }
    done.wait()
    if let launchError { fail("アプリを起動できません: \(appURL.path): \(launchError.localizedDescription)") }
    print("起動しました: \(appURL.path)")
}

// MARK: - 実行

func run(_ action: CLIAction) {
    switch action {
    case .help(let command):
        print(CLI.help(command))
    case .version:
        print("hac  \(HACVersion.semver)")
        // デーモンに繋がらなくても失敗にはしない（バージョン確認はインストール前にも使う）。
        do {
            let helper = try client.send(.status).version
            print("hacd \(helper)")
            if let message = HelperVersionCheck.compare(helperVersion: helper).message(self: "hac") {
                printError("警告: \(message)")
            }
        } catch {
            print("hacd (接続できません: \(socketPath))")
        }
    case .status(json: false):
        printStatus(send(.status))
    case .status(json: true):
        let encoder = IPCCodec.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            print(String(decoding: try encoder.encode(send(.status)), as: UTF8.self))
        } catch {
            fail("JSON にできません: \(error)")
        }
    case .open(let request):
        printStatus(send(.grant(request)))
    case .close:
        printStatus(send(.revokeGrants))
    case .cancel:
        printStatus(send(.cancelPendingOpen))
    case .showMode:
        let mode = send(.status).config.mode
        print("\(mode.cliName)  \(Describe.mode(mode))")
    case .setMode(let mode):
        var config = send(.status).config
        config.mode = mode
        printStatus(send(.setConfig(config)))
    case .trust(let name, let match):
        printStatus(send(.trustCurrent(name: name, match: match)))
    case .listeners:
        let listeners = send(.status).listeners
        if listeners.isEmpty { print("(待ち受けなし)") }
        listeners.forEach { l in
            let mark = l.isExposed ? (l.looksLikeDevServer ? "!!" : "! ") : "  "
            print("\(mark) \(l.command) (pid \(l.pid))  \(l.address):\(l.port)")
        }
    case .rules:
        print(send(.status).rules ?? "(ルールなし)", terminator: "")
    case .log:
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        let events = send(.status).events
        if events.isEmpty { print("(イベントなし)") }
        events.forEach { print("\(formatter.string(from: $0.at))  \($0.message)") }
    case .gui(let openSettings):
        openGUI(openSettings: openSettings)
    }
}

run(invocation.action)
