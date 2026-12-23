import Foundation
import HACCore

/// README のスクリーンショット用のデモモード（起動引数 --demo）。
/// デーモンにも実際の Wi-Fi にも触れず、ここで決め打ちした架空のデータを表示する。
/// 実在の SSID・MAC アドレス・アドレスは入れないこと（MAC はダミーの 00:11:22:… を使う）。
/// 撮影手順は scripts/screenshots.sh。
enum Demo {
    static let isOn = CommandLine.arguments.contains("--demo")

    /// --tab N で設定ウィンドウの最初のタブを選ぶ（0 始まり）。
    static var initialTab: Int {
        guard let i = CommandLine.arguments.firstIndex(of: "--tab"), i + 1 < CommandLine.arguments.count else { return 0 }
        return Int(CommandLine.arguments[i + 1]) ?? 0
    }

    static let snapshot = NetworkSnapshot(
        primaryInterface: "en0",
        isWiFi: true,
        gatewayIP: "192.168.1.1",
        gatewayMAC: "00:11:22:33:44:99",
        ssid: "Cafe_Free_WiFi",
        ssidSource: .app,
        interfaces: ["lo0", "en0", "utun4"],
        addresses: [InterfaceAddress(address: "192.168.1.23", prefixLength: 24)]
    )

    static let config = Config(
        mode: .trustedNetworks,
        delaySeconds: 30,
        trustedNetworks: [
            TrustedNetwork(name: "自宅", ssid: "Home-5G", gatewayMACs: ["00:11:22:33:44:55"], match: .ssidAndGateway, learnGatewayOnFirstUse: true),
            TrustedNetwork(name: "オフィス", ssid: "Office-WiFi", gatewayMACs: ["00:11:22:33:44:66"], match: .ssidAndGateway, learnGatewayOnFirstUse: true),
            TrustedNetwork(name: "自宅の有線", ssid: nil, gatewayMACs: ["00:11:22:33:44:77"], match: .gatewayOnly, learnGatewayOnFirstUse: false),
        ],
        alwaysAllow: [
            PortRule(proto: .tcp, ports: PortRange(22), source: "100.64.0.0/10", note: "VPN 経由の SSH"),
        ],
        exemptInterfacePrefixes: ["utun"],
        blockUDP: false,
        allowMDNS: true,
        blockPing: true
    )

    static let networks: [VisibleNetwork] = [
        VisibleNetwork(ssid: "Cafe_Free_WiFi", rssi: -48, isPreferred: false),
        VisibleNetwork(ssid: "Home-5G", rssi: nil, isPreferred: true),
        VisibleNetwork(ssid: "Office-WiFi", rssi: nil, isPreferred: true),
        VisibleNetwork(ssid: "Station_WiFi", rssi: -67, isPreferred: false),
        VisibleNetwork(ssid: "Printer-Setup", rssi: -79, isPreferred: false),
    ]

    static func status(now: Date, config: Config = Demo.config) -> Status {
        let joinedAt = now.addingTimeInterval(-25 * 60)
        let grants = [
            TemporaryGrant(scope: .ports(.tcp, [PortRange(5173)]), createdAt: now.addingTimeInterval(-60), expiresAt: now.addingTimeInterval(9 * 60), network: snapshot.networkKey),
        ]
        let decision = Policy.evaluate(config: config, snapshot: snapshot, runtime: RuntimeState(joinedAt: joinedAt, pendingCancelled: false, grants: grants, lockedDown: false), now: now)
        return Status(
            version: HACVersion.semver,
            dryRun: false,
            config: config,
            posture: decision.posture,
            snapshot: snapshot,
            generation: 1,
            joinedAt: joinedAt,
            grants: grants,
            listeners: [
                Listener(pid: 4821, command: "node", address: "*", port: 5173),
                Listener(pid: 3310, command: "com.docker.backend", address: "*", port: 3000),
                Listener(pid: 912, command: "ControlCenter", address: "*", port: 7000),
                Listener(pid: 2207, command: "postgres", address: "127.0.0.1", port: 5432),
            ],
            pf: PFHealth(enabled: true, anchorPointPresent: true, anchorLoaded: true, blockedPackets: 37, lastError: nil),
            rules: decision.rules.map(PFRules.render),
            events: [
                Event(at: now.addingTimeInterval(-60), message: "一時開放: TCP 5173 を 10 分"),
                Event(at: joinedAt.addingTimeInterval(2), message: "遮断: 信頼済みではないネットワーク（Cafe_Free_WiFi）"),
                Event(at: joinedAt, message: "ネットワークが変わりました: en0 / Cafe_Free_WiFi"),
                Event(at: now.addingTimeInterval(-3 * 3600), message: "開放: 信頼済みネットワーク「オフィス」"),
            ]
        )
    }
}
