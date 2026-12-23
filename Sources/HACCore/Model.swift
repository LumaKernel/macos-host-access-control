import Foundation

/// 保護モード。
/// 追加・変更時は Policy.evaluate の switch（網羅性チェックで検出される）と、
/// アプリの ModeDescriptions / CLI の parseMode を合わせて更新すること。
public enum ProtectionMode: String, Codable, Sendable, CaseIterable {
    /// 信頼ネットワークでは即開放、それ以外は遮断。
    case trustedNetworks
    /// 信頼ネットワークでも接続直後は遮断し、猶予時間が過ぎてから開放する。猶予中はキャンセルできる。
    case delayedTrust
    /// どのネットワークでも常に遮断。一時開放だけで開ける。
    case alwaysBlock
    /// 何もしない（pf ルールを外す）。
    case disabled
}

/// 信頼ネットワークの照合方法。
public enum TrustMatch: String, Codable, Sendable, CaseIterable {
    /// SSID とゲートウェイ MAC の両方が一致したときだけ信頼する。
    case ssidAndGateway
    /// SSID だけで信頼する（偽 AP に弱い）。
    case ssidOnly
    /// ゲートウェイ MAC だけで信頼する（有線 LAN 向け）。
    case gatewayOnly
}

public struct TrustedNetwork: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var name: String
    public var ssid: String?
    /// 正規化済み（小文字・2桁ゼロ埋め・コロン区切り）。
    public var gatewayMACs: [String]
    public var match: TrustMatch
    /// gatewayMACs が空のとき、最初に SSID で一致した接続のゲートウェイ MAC を記録する（TOFU）。
    public var learnGatewayOnFirstUse: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        ssid: String?,
        gatewayMACs: [String],
        match: TrustMatch,
        learnGatewayOnFirstUse: Bool
    ) {
        self.id = id
        self.name = name
        self.ssid = ssid
        self.gatewayMACs = gatewayMACs
        self.match = match
        self.learnGatewayOnFirstUse = learnGatewayOnFirstUse
    }
}

public enum IPProto: String, Codable, Sendable, CaseIterable {
    case tcp, udp
}

public struct PortRange: Codable, Sendable, Hashable {
    public var lower: Int
    public var upper: Int

    public init(_ lower: Int, _ upper: Int? = nil) {
        self.lower = lower
        self.upper = upper ?? lower
    }

    public var isValid: Bool { (1...65535).contains(lower) && (1...65535).contains(upper) && lower <= upper }

    public var description: String { lower == upper ? "\(lower)" : "\(lower)-\(upper)" }

    /// "5173" / "3000-3010" を解釈する。
    public static func parse(_ text: String) -> PortRange? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        switch parts.count {
        case 1:
            return Int(parts[0]).map { PortRange($0) }.flatMap { $0.isValid ? $0 : nil }
        case 2:
            guard let l = Int(parts[0]), let u = Int(parts[1]) else { return nil }
            let r = PortRange(l, u)
            return r.isValid ? r : nil
        default:
            return nil
        }
    }

    public static func parseList(_ text: String) -> [PortRange]? {
        let items = text.split(separator: ",").map(String.init)
        let parsed = items.compactMap(PortRange.parse)
        return parsed.count == items.count && !parsed.isEmpty ? parsed : nil
    }
}

/// 遮断中でも常に通すルール。
public struct PortRule: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var proto: IPProto
    public var ports: PortRange
    /// 送信元の制限（CIDR）。nil なら全送信元。
    public var source: String?
    public var note: String

    public init(id: UUID = UUID(), proto: IPProto, ports: PortRange, source: String?, note: String) {
        self.id = id
        self.proto = proto
        self.ports = ports
        self.source = source
        self.note = note
    }
}

public struct Config: Codable, Sendable, Equatable {
    public var mode: ProtectionMode
    /// delayedTrust の猶予秒数。
    public var delaySeconds: Int
    public var trustedNetworks: [TrustedNetwork]
    public var alwaysAllow: [PortRule]
    /// この接頭辞のインターフェースは常に通す（例: utun = Tailscale / VPN）。
    public var exemptInterfacePrefixes: [String]
    /// UDP の着信も遮断する（DHCP は常に許可）。
    public var blockUDP: Bool
    /// blockUDP のとき mDNS(5353) を許可する（AirDrop / AirPlay / Bonjour 用）。
    public var allowMDNS: Bool
    /// ping（ICMP echo request）への応答を止める。
    public var blockPing: Bool

    public static let `default` = Config(
        mode: .trustedNetworks,
        delaySeconds: 30,
        trustedNetworks: [],
        alwaysAllow: [],
        exemptInterfacePrefixes: ["utun"],
        blockUDP: false,
        allowMDNS: true,
        blockPing: true
    )

    public init(
        mode: ProtectionMode,
        delaySeconds: Int,
        trustedNetworks: [TrustedNetwork],
        alwaysAllow: [PortRule],
        exemptInterfacePrefixes: [String],
        blockUDP: Bool,
        allowMDNS: Bool,
        blockPing: Bool
    ) {
        self.mode = mode
        self.delaySeconds = delaySeconds
        self.trustedNetworks = trustedNetworks
        self.alwaysAllow = alwaysAllow
        self.exemptInterfacePrefixes = exemptInterfacePrefixes
        self.blockUDP = blockUDP
        self.allowMDNS = allowMDNS
        self.blockPing = blockPing
    }

    // 項目追加時に古い設定ファイルを読めるよう、欠けている項目はデフォルトで補う。
    // 新しいプロパティを足したら CodingKeys と init(from:) の両方に追加すること。
    private enum CodingKeys: String, CodingKey {
        case mode, delaySeconds, trustedNetworks, alwaysAllow, exemptInterfacePrefixes, blockUDP, allowMDNS, blockPing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config.default
        mode = try c.decodeIfPresent(ProtectionMode.self, forKey: .mode) ?? d.mode
        delaySeconds = try c.decodeIfPresent(Int.self, forKey: .delaySeconds) ?? d.delaySeconds
        trustedNetworks = try c.decodeIfPresent([TrustedNetwork].self, forKey: .trustedNetworks) ?? d.trustedNetworks
        alwaysAllow = try c.decodeIfPresent([PortRule].self, forKey: .alwaysAllow) ?? d.alwaysAllow
        exemptInterfacePrefixes = try c.decodeIfPresent([String].self, forKey: .exemptInterfacePrefixes) ?? d.exemptInterfacePrefixes
        blockUDP = try c.decodeIfPresent(Bool.self, forKey: .blockUDP) ?? d.blockUDP
        allowMDNS = try c.decodeIfPresent(Bool.self, forKey: .allowMDNS) ?? d.allowMDNS
        blockPing = try c.decodeIfPresent(Bool.self, forKey: .blockPing) ?? d.blockPing
    }

    /// pf ルールに埋め込む値を検証する。IPC 経由で書き換えられるので、ここを通らない設定は保存しない。
    public func validationErrors() -> [String] {
        let delayErrors = (0...3600).contains(delaySeconds) ? [] : ["猶予秒数は 0〜3600 にしてください: \(delaySeconds)"]
        let ifaceErrors = exemptInterfacePrefixes
            .filter { !Validation.isInterfaceName($0) }
            .map { "インターフェース名が不正です: \($0)" }
        let ruleErrors = alwaysAllow.flatMap { rule -> [String] in
            let portError = rule.ports.isValid ? [] : ["ポートが不正です: \(rule.ports.description)"]
            let sourceError = rule.source.map { Validation.isCIDR($0) ? [] : ["送信元が不正です: \($0)"] } ?? []
            return portError + sourceError
        }
        let macErrors = trustedNetworks
            .flatMap(\.gatewayMACs)
            .filter { MAC.normalize($0) != $0 }
            .map { "MAC アドレスが不正です: \($0)" }
        let matchErrors = trustedNetworks.flatMap { net -> [String] in
            switch net.match {
            case .ssidAndGateway, .ssidOnly:
                return (net.ssid?.isEmpty ?? true) ? ["\(net.name): SSID が必要です"] : []
            case .gatewayOnly:
                return net.gatewayMACs.isEmpty ? ["\(net.name): ゲートウェイ MAC が必要です"] : []
            }
        }
        return delayErrors + ifaceErrors + ruleErrors + macErrors + matchErrors
    }
}

public enum GrantScope: Codable, Sendable, Hashable {
    /// すべての着信を開ける。
    case all
    /// 指定ポートだけ開ける。
    case ports(IPProto, [PortRange])
}

/// 一時開放。デーモン再起動で消える（再起動時は閉じた状態から始める）。
/// 開けたときのネットワークに結びつき、別のネットワークでは効かない（Policy.staleGrants で失効させる）。
public struct TemporaryGrant: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var scope: GrantScope
    public var createdAt: Date
    public var expiresAt: Date
    /// 開けたときのネットワーク。nil（古いデーモンが作ったもの）はどのネットワークでも効かない。
    public var network: NetworkKey?

    public init(id: UUID = UUID(), scope: GrantScope, createdAt: Date, expiresAt: Date, network: NetworkKey?) {
        self.id = id
        self.scope = scope
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.network = network
    }
}

public enum SSIDSource: String, Codable, Sendable {
    /// デーモン自身が CoreWLAN で取得した。
    case system
    /// メニューバーアプリが位置情報の権限で取得して報告した。
    case app
    case unknown
}

public struct NetworkSnapshot: Codable, Sendable, Equatable {
    public var primaryInterface: String?
    public var isWiFi: Bool
    public var gatewayIP: String?
    public var gatewayMAC: String?
    public var ssid: String?
    public var ssidSource: SSIDSource
    /// UP 状態のインターフェース名。
    public var interfaces: [String]
    /// 主インターフェースのアドレス。
    public var addresses: [InterfaceAddress]

    public init(
        primaryInterface: String?,
        isWiFi: Bool,
        gatewayIP: String?,
        gatewayMAC: String?,
        ssid: String?,
        ssidSource: SSIDSource,
        interfaces: [String],
        addresses: [InterfaceAddress]
    ) {
        self.primaryInterface = primaryInterface
        self.isWiFi = isWiFi
        self.gatewayIP = gatewayIP
        self.gatewayMAC = gatewayMAC
        self.ssid = ssid
        self.ssidSource = ssidSource
        self.interfaces = interfaces
        self.addresses = addresses
    }

    // アプリとデーモンの版が違っても読めるよう、後から足した項目は欠けていたら既定値にする。
    // 新しいプロパティを足したら CodingKeys と init(from:) の両方に追加すること。
    private enum CodingKeys: String, CodingKey {
        case primaryInterface, isWiFi, gatewayIP, gatewayMAC, ssid, ssidSource, interfaces, addresses
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        primaryInterface = try c.decodeIfPresent(String.self, forKey: .primaryInterface)
        isWiFi = try c.decode(Bool.self, forKey: .isWiFi)
        gatewayIP = try c.decodeIfPresent(String.self, forKey: .gatewayIP)
        gatewayMAC = try c.decodeIfPresent(String.self, forKey: .gatewayMAC)
        ssid = try c.decodeIfPresent(String.self, forKey: .ssid)
        ssidSource = try c.decode(SSIDSource.self, forKey: .ssidSource)
        interfaces = try c.decode([String].self, forKey: .interfaces)
        addresses = try c.decodeIfPresent([InterfaceAddress].self, forKey: .addresses) ?? []
    }

    public static let empty = NetworkSnapshot(
        primaryInterface: nil, isWiFi: false, gatewayIP: nil, gatewayMAC: nil, ssid: nil, ssidSource: .unknown, interfaces: [], addresses: []
    )

    /// 一時開放を結びつけるネットワーク。つながっていなければ nil。
    public var networkKey: NetworkKey? {
        primaryInterface.map { NetworkKey(interface: $0, gatewayIP: gatewayIP, gatewayMAC: gatewayMAC) }
    }

    /// 「別のネットワークに移った」とみなす指標。アプリ報告の SSID は含めない（報告で世代が変わり続けるのを防ぐ）。
    public func fingerprint(systemSSID: String?) -> String {
        [primaryInterface ?? "-", gatewayIP ?? "-", gatewayMAC ?? "-", systemSSID ?? "-"].joined(separator: "|")
    }
}

public struct Listener: Codable, Sendable, Hashable, Identifiable {
    public var pid: Int
    public var command: String
    public var address: String
    public var port: Int

    public init(pid: Int, command: String, address: String, port: Int) {
        self.pid = pid
        self.command = command
        self.address = address
        self.port = port
    }

    public var id: String { "\(pid)-\(address)-\(port)" }

    /// ループバック以外（ワイルドカード含む）で待ち受けているか。
    public var isExposed: Bool {
        !(address.hasPrefix("127.") || address == "[::1]" || address == "::1" || address == "localhost")
    }

    /// 開発サーバーらしいプロセスか（強調表示用）。
    public var looksLikeDevServer: Bool {
        let devCommands = ["node", "bun", "deno", "python", "python3", "ruby", "php", "java", "com.docker", "vite", "next-server", "esbuild", "prisma", "uvicorn", "gunicorn", "rails", "puma", "beam.smp", "dotnet", "go"]
        let lower = command.lowercased()
        return devCommands.contains { lower == $0 || lower.hasPrefix($0) }
    }
}

public enum MAC {
    /// "a:b:c:d:e:f" / "AA-BB-..." → "0a:0b:0c:0d:0e:0f"。不正なら nil。
    public static func normalize(_ text: String) -> String? {
        let parts = text.split(whereSeparator: { $0 == ":" || $0 == "-" }).map(String.init)
        guard parts.count == 6 else { return nil }
        let octets = parts.compactMap { p -> String? in
            guard (1...2).contains(p.count), let v = UInt8(p, radix: 16) else { return nil }
            return String(format: "%02x", v)
        }
        return octets.count == 6 ? octets.joined(separator: ":") : nil
    }
}

public enum Validation {
    public static func isInterfaceName(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 15 && s.allSatisfy { ($0.isASCII && $0.isLetter && $0.isLowercase) || ($0.isASCII && $0.isNumber) }
    }

    public static func isCIDR(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count) else { return false }
        let addr = parts[0]
        var v4 = in_addr()
        var v6 = in6_addr()
        let isV4 = inet_pton(AF_INET, addr, &v4) == 1
        let isV6 = !isV4 && inet_pton(AF_INET6, addr, &v6) == 1
        guard isV4 || isV6 else { return false }
        guard parts.count == 2 else { return true }
        guard let prefix = Int(parts[1]) else { return false }
        return (0...(isV4 ? 32 : 128)).contains(prefix)
    }
}
