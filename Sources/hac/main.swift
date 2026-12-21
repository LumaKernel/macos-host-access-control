import Foundation
import HACCore

let usage = """
使い方: hac [--socket PATH] <コマンド>

  status                 現在の状態
  open [時間] [--port P] 一時開放（時間の既定は 10m。P は 5173 / 3000-3010 / 80,443）
       [--udp]           --port と一緒に使うと UDP を開ける
  close                  一時開放をすべて取り消す
  cancel                 遅延モードの開放をキャンセル（このネットワークにいる間は遮断）
  mode <モード>          trusted | delayed | always | off
  trust [名前] [--ssid-only | --gateway-only]
                         今のネットワークを信頼済みに追加（既定は SSID + ゲートウェイ MAC）
  listeners              ループバック以外で待ち受けているプロセス
  rules                  適用中の遮断ルール
  log                    最近のイベント
  json                   ステータスを JSON で出力
"""

var args = Array(CommandLine.arguments.dropFirst())
func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), args.indices.contains(i + 1) else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}
func takeFlag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("hac: \(message)\n".utf8))
    exit(1)
}

func parseMode(_ text: String) -> ProtectionMode? {
    switch text {
    case "trusted", "trustedNetworks": return .trustedNetworks
    case "delayed", "delayedTrust": return .delayedTrust
    case "always", "alwaysBlock": return .alwaysBlock
    case "off", "disabled": return .disabled
    default: return nil
    }
}

let client = IPCClient(socketPath: takeOption("--socket") ?? IPCPaths.defaultSocket)
func send(_ request: Request) -> Status {
    do {
        return try client.send(request)
    } catch {
        fail("\(error)")
    }
}

func printStatus(_ s: Status) {
    let now = Date()
    let net = s.snapshot
    print("状態:     \(Describe.posture(s.posture, now: now))\(s.dryRun ? "  [動作確認モード]" : "")")
    print("モード:   \(Describe.mode(s.config.mode))")
    print("接続先:   \(net.primaryInterface ?? "なし")\(net.isWiFi ? " (Wi-Fi)" : "")  SSID: \(net.ssid ?? "不明")（\(net.ssidSource.rawValue)）")
    print("ゲートウェイ: \(net.gatewayIP ?? "-")  MAC: \(net.gatewayMAC ?? "-")")
    if !s.grants.isEmpty {
        print("一時開放: \(s.grants.map { Describe.grant($0, now: now) }.joined(separator: " / "))")
    }
    let pfLine = "遮断機能: \(s.pf.enabled ? "動作中" : "停止中")  ルール: \(s.pf.anchorLoaded ? "反映済み" : "未反映")  遮断した通信: \(s.pf.blockedPackets) 件"
    print(pfLine)
    if let error = s.pf.lastError { print("エラー:   \(error)") }
    let exposed = s.listeners.filter(\.isExposed)
    if !exposed.isEmpty {
        print("外向きの待ち受け: \(exposed.map { "\($0.command):\($0.port)" }.joined(separator: ", "))")
    }
}

let command = args.first ?? "status"
args = Array(args.dropFirst())

switch command {
case "status":
    printStatus(send(.status))
case "open":
    let udp = takeFlag("--udp")
    let portText = takeOption("--port")
    let ports: [PortRange]? = portText.map { PortRange.parseList($0) ?? [] }
    if let portText, ports?.isEmpty ?? false { fail("ポートを解釈できません: \(portText)") }
    let durationText = args.first ?? "10m"
    guard let seconds = Parsers.duration(durationText) else { fail("時間を解釈できません: \(durationText)") }
    let proto: IPProto = udp ? .udp : .tcp
    let scope: GrantScope = ports.map { GrantScope.ports(proto, $0) } ?? .all
    printStatus(send(.grant(GrantRequest(scope: scope, seconds: seconds))))
case "close":
    printStatus(send(.revokeGrants))
case "cancel":
    printStatus(send(.cancelPendingOpen))
case "mode":
    guard let text = args.first, let mode = parseMode(text) else { fail("モードを指定してください: trusted | delayed | always | off") }
    var config = send(.status).config
    config.mode = mode
    printStatus(send(.setConfig(config)))
case "trust":
    let match: TrustMatch = takeFlag("--ssid-only") ? .ssidOnly : (takeFlag("--gateway-only") ? .gatewayOnly : .ssidAndGateway)
    printStatus(send(.trustCurrent(name: args.joined(separator: " "), match: match)))
case "listeners":
    let s = send(.status)
    s.listeners.forEach { l in
        let mark = l.isExposed ? (l.looksLikeDevServer ? "!!" : "! ") : "  "
        print("\(mark) \(l.command) (pid \(l.pid))  \(l.address):\(l.port)")
    }
case "rules":
    print(send(.status).rules ?? "(ルールなし)", terminator: "")
case "log":
    let formatter = DateFormatter()
    formatter.dateFormat = "MM-dd HH:mm:ss"
    send(.status).events.forEach { print("\(formatter.string(from: $0.at))  \($0.message)") }
case "json":
    let encoder = IPCCodec.encoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try! encoder.encode(send(.status)), as: UTF8.self))
case "help", "-h", "--help":
    print(usage)
default:
    fail("不明なコマンド: \(command)\n\n\(usage)")
}
