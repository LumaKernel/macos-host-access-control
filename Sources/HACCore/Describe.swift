import Foundation

/// CLI とアプリで共有する表示文言。enum を増やしたら switch の網羅性チェックで気づける。
public enum Describe {
    public static func mode(_ mode: ProtectionMode) -> String {
        switch mode {
        case .trustedNetworks: return "信頼ネットワーク以外を遮断"
        case .delayedTrust: return "遮断して猶予後に開放"
        case .alwaysBlock: return "常に遮断"
        case .disabled: return "無効"
        }
    }

    public static func modeDetail(_ mode: ProtectionMode) -> String {
        switch mode {
        case .trustedNetworks: return "信頼済みのネットワークにつながったらすぐ開放します。それ以外では外からの TCP 接続を遮断します。"
        case .delayedTrust: return "どのネットワークでも接続直後は遮断します。信頼済みなら猶予時間のあとに開放し、その間はキャンセルできます。"
        case .alwaysBlock: return "どのネットワークでも遮断します。開けるのは一時開放したときだけです。"
        case .disabled: return "遮断ルールを外し、何も遮断しません。"
        }
    }

    public static func match(_ match: TrustMatch) -> String {
        switch match {
        case .ssidAndGateway: return "SSID + ゲートウェイ MAC"
        case .ssidOnly: return "SSID のみ"
        case .gatewayOnly: return "ゲートウェイ MAC のみ"
        }
    }

    public static func posture(_ posture: Posture, now: Date = Date()) -> String {
        switch posture {
        case .disabled:
            return "無効（遮断していません）"
        case .open(.trusted(let name)):
            return "開放中（信頼: \(name)）"
        case .open(.temporary(let until)):
            return "一時開放中（残り \(remaining(until, now: now))）"
        case .pendingOpen(let name, let opensAt):
            return "遮断中（\(name) を \(remaining(opensAt, now: now)) 後に開放）"
        case .blocked(let reason):
            return "遮断中（\(blockReason(reason))）"
        }
    }

    public static func blockReason(_ reason: BlockReason) -> String {
        switch reason {
        case .untrustedNetwork: return "信頼していないネットワーク"
        case .ssidUnverified(let name): return "\(name) の SSID を確認できません"
        case .alwaysBlockMode: return "常に遮断モード"
        case .userCancelled(let name): return "\(name) の開放をキャンセル済み"
        case .noNetwork: return "ネットワーク未接続"
        case .verifying: return "ネットワークを確認中"
        }
    }

    public static func grant(_ grant: TemporaryGrant, now: Date = Date()) -> String {
        let what: String = {
            switch grant.scope {
            case .all: return "すべて"
            case .ports(let proto, let ranges): return "\(proto.rawValue) \(ranges.map(\.description).joined(separator: ","))"
            }
        }()
        return "\(what)（残り \(remaining(grant.expiresAt, now: now))）"
    }

    public static func remaining(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now).rounded(.up)))
        if seconds >= 3600 { return "\(seconds / 3600)時間\((seconds % 3600) / 60)分" }
        if seconds >= 60 { return "\(seconds / 60)分\(seconds % 60)秒" }
        return "\(seconds)秒"
    }
}
