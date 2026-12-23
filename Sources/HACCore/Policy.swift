import Foundation

public enum OpenReason: Codable, Sendable, Equatable {
    case trusted(name: String)
    case temporary(until: Date)
}

public enum BlockReason: Codable, Sendable, Equatable {
    case untrustedNetwork
    /// ゲートウェイ等は一致したが SSID が確認できず信頼できない（アプリ未起動・位置情報未許可）。
    case ssidUnverified(name: String)
    case alwaysBlockMode
    /// 遅延モードの開放をユーザーがキャンセルした（ネットワークが変わるまで遮断）。
    case userCancelled(name: String)
    case noNetwork
    /// ネットワークが変わったかもしれない（スリープ・リンク断・アクセスポイントの変化）ので、調べ直すまで遮断している。
    case verifying
}

public enum Posture: Codable, Sendable, Equatable {
    case disabled
    case open(OpenReason)
    case blocked(BlockReason)
    case pendingOpen(name: String, opensAt: Date)

    public var isOpen: Bool {
        switch self {
        case .open, .disabled: return true
        case .blocked, .pendingOpen: return false
        }
    }
}

/// デーモンが保持する実行時状態のうち、判定に必要なもの。
public struct RuntimeState: Sendable, Equatable {
    /// 現在のネットワークに接続した（とみなした）時刻。
    public var joinedAt: Date
    /// 現在のネットワークで遅延開放がキャンセルされたか。
    public var pendingCancelled: Bool
    public var grants: [TemporaryGrant]
    /// ネットワークを調べ直すまで、信頼済みでも一時開放があっても遮断する。
    public var lockedDown: Bool

    public init(joinedAt: Date, pendingCancelled: Bool, grants: [TemporaryGrant], lockedDown: Bool) {
        self.joinedAt = joinedAt
        self.pendingCancelled = pendingCancelled
        self.grants = grants
        self.lockedDown = lockedDown
    }
}

public enum TrustMatchResult: Equatable, Sendable {
    /// learnMAC があれば、その MAC を entry に記録すべき。
    case matched(TrustedNetwork, learnMAC: String?)
    case ssidUnverified(TrustedNetwork)
    case none
}

public struct GatewayLearning: Equatable, Sendable {
    public var networkID: UUID
    public var mac: String
}

public struct Decision: Equatable, Sendable {
    public var posture: Posture
    /// nil なら pf ルールを外す。
    public var rules: RuleSpec?
    public var learn: GatewayLearning?
}

public enum Policy {
    public static func matchTrusted(_ networks: [TrustedNetwork], snapshot: NetworkSnapshot) -> TrustMatchResult {
        let results = networks.map { matchOne($0, snapshot: snapshot) }
        if let matched = results.first(where: { if case .matched = $0 { return true } else { return false } }) {
            return matched
        }
        return results.first(where: { if case .ssidUnverified = $0 { return true } else { return false } }) ?? .none
    }

    static func matchOne(_ net: TrustedNetwork, snapshot: NetworkSnapshot) -> TrustMatchResult {
        let gatewayKnown = snapshot.gatewayMAC != nil
        let gatewayMatches = snapshot.gatewayMAC.map { net.gatewayMACs.contains($0) } ?? false
        let ssidMatches: Bool? = snapshot.ssid.map { $0 == net.ssid }

        switch net.match {
        case .gatewayOnly:
            return gatewayMatches ? .matched(net, learnMAC: nil) : .none
        case .ssidOnly:
            switch ssidMatches {
            case .some(true): return .matched(net, learnMAC: nil)
            case .some(false): return .none
            case .none: return snapshot.isWiFi ? .ssidUnverified(net) : .none
            }
        case .ssidAndGateway:
            let canLearn = net.learnGatewayOnFirstUse && net.gatewayMACs.isEmpty && gatewayKnown
            switch ssidMatches {
            case .some(true):
                if gatewayMatches { return .matched(net, learnMAC: nil) }
                if canLearn { return .matched(net, learnMAC: snapshot.gatewayMAC) }
                return .none
            case .some(false):
                return .none
            case .none:
                // SSID が読めないときは、ゲートウェイが一致していても信頼しない（fail-closed）。
                return (gatewayMatches && snapshot.isWiFi) ? .ssidUnverified(net) : .none
            }
        }
    }

    /// 今のネットワークとは別のネットワークで開けた一時開放（失効させるもの）。
    /// つながっていない・調べている途中（snapshot.networkKey が nil）なら、まだ別とは言えないので残す。
    public static func staleGrants(_ grants: [TemporaryGrant], snapshot: NetworkSnapshot) -> [TemporaryGrant] {
        guard let key = snapshot.networkKey else { return [] }
        return grants.filter { $0.network != key }
    }

    public static func evaluate(config: Config, snapshot: NetworkSnapshot, runtime: RuntimeState, now: Date) -> Decision {
        // 一時開放が効くのは、開けたときと同じネットワークにいて、調べ直しの途中でないときだけ。
        let activeGrants = runtime.lockedDown
            ? []
            : runtime.grants.filter { $0.expiresAt > now && $0.network != nil && $0.network == snapshot.networkKey }
        let fullGrantUntil = activeGrants
            .filter { $0.scope == .all }
            .map(\.expiresAt)
            .max()

        let match = matchTrusted(config.trustedNetworks, snapshot: snapshot)
        let hasNetwork = snapshot.primaryInterface != nil

        let basePosture: Posture = {
            switch config.mode {
            case .disabled:
                return .disabled
            case .alwaysBlock:
                return .blocked(.alwaysBlockMode)
            case .trustedNetworks:
                guard hasNetwork else { return .blocked(.noNetwork) }
                guard !runtime.lockedDown else { return .blocked(.verifying) }
                switch match {
                case .matched(let net, _): return .open(.trusted(name: net.name))
                case .ssidUnverified(let net): return .blocked(.ssidUnverified(name: net.name))
                case .none: return .blocked(.untrustedNetwork)
                }
            case .delayedTrust:
                guard hasNetwork else { return .blocked(.noNetwork) }
                guard !runtime.lockedDown else { return .blocked(.verifying) }
                switch match {
                case .matched(let net, _):
                    if runtime.pendingCancelled { return .blocked(.userCancelled(name: net.name)) }
                    let opensAt = runtime.joinedAt.addingTimeInterval(TimeInterval(config.delaySeconds))
                    return now >= opensAt ? .open(.trusted(name: net.name)) : .pendingOpen(name: net.name, opensAt: opensAt)
                case .ssidUnverified(let net): return .blocked(.ssidUnverified(name: net.name))
                case .none: return .blocked(.untrustedNetwork)
                }
            }
        }()

        let posture: Posture = {
            switch basePosture {
            case .disabled, .open: return basePosture
            case .blocked, .pendingOpen:
                return fullGrantUntil.map { .open(.temporary(until: $0)) } ?? basePosture
            }
        }()

        let learn: GatewayLearning? = {
            guard case .open(.trusted) = posture, case .matched(let net, let mac?) = match else { return nil }
            return GatewayLearning(networkID: net.id, mac: mac)
        }()

        let rules: RuleSpec? = {
            switch posture {
            case .disabled:
                return nil
            case .open, .blocked, .pendingOpen:
                return buildRuleSpec(config: config, snapshot: snapshot, posture: posture, activeGrants: activeGrants)
            }
        }()

        return Decision(posture: posture, rules: rules, learn: learn)
    }

    static func buildRuleSpec(config: Config, snapshot: NetworkSnapshot, posture: Posture, activeGrants: [TemporaryGrant]) -> RuleSpec {
        let exempt = snapshot.interfaces
            .filter { iface in config.exemptInterfacePrefixes.contains { iface.hasPrefix($0) } }
            .filter(Validation.isInterfaceName)
            .sorted()

        let (openAll, openNetworks): (Bool, [OpenNetwork]) = {
            switch posture {
            case .open(.temporary): return (true, [])
            case .open(.trusted): return (false, trustedOpenings(snapshot))
            case .disabled, .blocked, .pendingOpen: return (false, [])
            }
        }()

        let configured = config.alwaysAllow.map { AllowRule(proto: $0.proto, ports: $0.ports, source: $0.source) }
        let granted = activeGrants.flatMap { grant -> [AllowRule] in
            switch grant.scope {
            case .all: return []
            case .ports(let proto, let ranges): return ranges.map { AllowRule(proto: proto, ports: $0, source: nil) }
            }
        }

        return RuleSpec(
            exemptInterfaces: exempt,
            openNetworks: openNetworks,
            openAll: openAll,
            allow: (configured + granted).filter { $0.ports.isValid && ($0.source.map(Validation.isCIDR) ?? true) },
            blockUDP: config.blockUDP,
            allowMDNS: config.allowMDNS,
            blockPing: config.blockPing
        )
    }

    /// 信頼ネットワークで開けるのは、主インターフェースに届く「自分のサブネットから自分のアドレス宛て」だけ。
    /// 別のネットワークに移るとアドレスが変わるので、デーモンが気づく前でもこのルールは当たらなくなる。
    /// リンクローカル（fe80::/10・169.254/16）はどのネットワークでも同じになりうるので開けない。
    static func trustedOpenings(_ snapshot: NetworkSnapshot) -> [OpenNetwork] {
        guard let interface = snapshot.primaryInterface, Validation.isInterfaceName(interface) else { return [] }
        return snapshot.addresses
            .filter { !$0.isLinkLocal && Validation.isCIDR($0.address) }
            .compactMap { address in address.subnet.map { OpenNetwork(interface: interface, source: $0, destination: address.address) } }
            .reduce(into: [OpenNetwork]()) { acc, item in if !acc.contains(item) { acc.append(item) } }
    }
}
