import Foundation
import Testing
@testable import HACCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let homeMAC = "00:11:22:33:44:55"
private let homeAddresses = [
    InterfaceAddress(address: "192.168.1.23", prefixLength: 24),
    InterfaceAddress(address: "fe80::1c2b:3a4d:5e6f:7081", prefixLength: 64),
    InterfaceAddress(address: "2001:db8:1::23", prefixLength: 64),
]
private let homeOpenings = [
    OpenNetwork(interface: "en0", source: "192.168.1.0/24", destination: "192.168.1.23"),
    OpenNetwork(interface: "en0", source: "2001:db8:1::/64", destination: "2001:db8:1::23"),
]

private func wifi(ssid: String?, mac: String? = homeMAC, addresses: [InterfaceAddress] = homeAddresses) -> NetworkSnapshot {
    NetworkSnapshot(
        primaryInterface: "en0", isWiFi: true, gatewayIP: "192.168.1.1", gatewayMAC: mac,
        ssid: ssid, ssidSource: ssid == nil ? .unknown : .app, interfaces: ["en0", "lo0", "utun3"], addresses: addresses
    )
}

/// wifi() のネットワークで開けた一時開放。
private func grant(_ scope: GrantScope, until seconds: TimeInterval, on snapshot: NetworkSnapshot = wifi(ssid: nil)) -> TemporaryGrant {
    TemporaryGrant(scope: scope, createdAt: t0, expiresAt: t0.addingTimeInterval(seconds), network: snapshot.networkKey)
}

private func home(match: TrustMatch = .ssidAndGateway, macs: [String] = [homeMAC], learn: Bool = false) -> TrustedNetwork {
    TrustedNetwork(name: "Home", ssid: "HomeNet", gatewayMACs: macs, match: match, learnGatewayOnFirstUse: learn)
}

private func config(_ mode: ProtectionMode, _ nets: [TrustedNetwork] = [home()]) -> Config {
    var c = Config.default
    c.mode = mode
    c.trustedNetworks = nets
    return c
}

private func runtime(joinedAt: Date = t0, cancelled: Bool = false, grants: [TemporaryGrant] = [], lockedDown: Bool = false) -> RuntimeState {
    RuntimeState(joinedAt: joinedAt, pendingCancelled: cancelled, grants: grants, lockedDown: lockedDown)
}

@Suite("Policy.evaluate")
struct PolicyTests {
    @Test("信頼モード: 信頼済み Wi-Fi なら自分のサブネットから自分のアドレス宛てだけ開放（リンクローカルは開けない）")
    func trustedOpensOwnSubnetOnly() {
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0)
        #expect(d.posture == .open(.trusted(name: "Home")))
        #expect(d.rules?.openNetworks == homeOpenings)
        #expect(d.rules?.exemptInterfaces == ["utun3"])
        #expect(d.rules?.openAll == false)
    }

    @Test("信頼モード: SSID が同じでもゲートウェイ MAC が違えば遮断（偽 AP）")
    func spoofedSSIDBlocked() {
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: wifi(ssid: "HomeNet", mac: "02:00:00:00:00:01"), runtime: runtime(), now: t0)
        #expect(d.posture == .blocked(.untrustedNetwork))
        #expect(d.rules?.openNetworks == [])
    }

    @Test("信頼モード: SSID が読めなければゲートウェイが一致しても遮断し、理由を示す")
    func unknownSSIDFailsClosed() {
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: wifi(ssid: nil), runtime: runtime(), now: t0)
        #expect(d.posture == .blocked(.ssidUnverified(name: "Home")))
    }

    @Test("gatewayOnly は SSID なしでも一致する（有線向け）")
    func gatewayOnly() {
        let d = Policy.evaluate(config: config(.trustedNetworks, [home(match: .gatewayOnly)]), snapshot: wifi(ssid: nil), runtime: runtime(), now: t0)
        #expect(d.posture == .open(.trusted(name: "Home")))
    }

    @Test("TOFU: MAC 未記録なら SSID 一致で開放し、記録指示を返す")
    func learnsGateway() {
        let net = home(macs: [], learn: true)
        let d = Policy.evaluate(config: config(.trustedNetworks, [net]), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0)
        #expect(d.posture == .open(.trusted(name: "Home")))
        #expect(d.learn == GatewayLearning(networkID: net.id, mac: homeMAC))
    }

    @Test("TOFU が無効で MAC 未記録なら一致しない")
    func noLearnNoMatch() {
        let d = Policy.evaluate(config: config(.trustedNetworks, [home(macs: [], learn: false)]), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0)
        #expect(d.posture == .blocked(.untrustedNetwork))
    }

    @Test("遅延モード: 猶予中は遮断して開放予定時刻を返し、過ぎたら開放")
    func delayed() {
        let c = config(.delayedTrust)
        let pending = Policy.evaluate(config: c, snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0.addingTimeInterval(10))
        #expect(pending.posture == .pendingOpen(name: "Home", opensAt: t0.addingTimeInterval(30)))
        #expect(pending.rules?.openNetworks == [])
        #expect(pending.learn == nil)
        let opened = Policy.evaluate(config: c, snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0.addingTimeInterval(30))
        #expect(opened.posture == .open(.trusted(name: "Home")))
    }

    @Test("遅延モード: キャンセルすると猶予後も遮断")
    func delayedCancelled() {
        let d = Policy.evaluate(config: config(.delayedTrust), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(cancelled: true), now: t0.addingTimeInterval(999))
        #expect(d.posture == .blocked(.userCancelled(name: "Home")))
    }

    @Test("常に遮断モード: 信頼済みでも遮断。全開放の一時許可だけが開ける")
    func alwaysBlock() {
        let c = config(.alwaysBlock)
        let blocked = Policy.evaluate(config: c, snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0)
        #expect(blocked.posture == .blocked(.alwaysBlockMode))
        let open = Policy.evaluate(config: c, snapshot: wifi(ssid: "HomeNet"), runtime: runtime(grants: [grant(.all, until: 600)]), now: t0)
        #expect(open.posture == .open(.temporary(until: t0.addingTimeInterval(600))))
        #expect(open.rules?.openAll == true)
    }

    @Test("ポート指定の一時許可は遮断のまま allow に入り、期限切れは無視される")
    func portGrants() {
        let live = grant(.ports(.tcp, [PortRange(5173)]), until: 60)
        let dead = grant(.ports(.tcp, [PortRange(3000)]), until: 0)
        let d = Policy.evaluate(config: config(.alwaysBlock), snapshot: wifi(ssid: nil), runtime: runtime(grants: [live, dead]), now: t0)
        #expect(d.posture == .blocked(.alwaysBlockMode))
        #expect(d.rules?.allow == [AllowRule(proto: .tcp, ports: PortRange(5173), source: nil)])
    }

    @Test("無効モードはルールなし")
    func disabled() {
        let d = Policy.evaluate(config: config(.disabled), snapshot: wifi(ssid: nil), runtime: runtime(), now: t0)
        #expect(d.posture == .disabled)
        #expect(d.rules == nil)
    }

    @Test("ネットワーク未接続は遮断")
    func noNetwork() {
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: .empty, runtime: runtime(), now: t0)
        #expect(d.posture == .blocked(.noNetwork))
    }

    @Test("確認中（スリープ・リンク断・変化の検知のあと）は、信頼済みでも一時開放があっても遮断する")
    func lockedDown() {
        let grants = [grant(.all, until: 600), grant(.ports(.tcp, [PortRange(5173)]), until: 600)]
        for mode in [ProtectionMode.trustedNetworks, .delayedTrust] {
            let d = Policy.evaluate(config: config(mode), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(grants: grants, lockedDown: true), now: t0.addingTimeInterval(999))
            #expect(d.posture == .blocked(.verifying), "\(mode)")
            #expect(d.rules?.openNetworks == [], "\(mode)")
            #expect(d.rules?.allow == [], "\(mode)")
            #expect(d.rules?.openAll == false, "\(mode)")
        }
        let always = Policy.evaluate(config: config(.alwaysBlock), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(grants: grants, lockedDown: true), now: t0)
        #expect(always.posture == .blocked(.alwaysBlockMode))
        #expect(always.rules?.allow == [])
        #expect(Policy.evaluate(config: config(.disabled), snapshot: wifi(ssid: nil), runtime: runtime(lockedDown: true), now: t0).rules == nil)
    }

    @Test("一時開放は開けたネットワークでだけ効く")
    func grantsBoundToNetwork() {
        let cafe = NetworkSnapshot(
            primaryInterface: "en0", isWiFi: true, gatewayIP: "192.168.1.1", gatewayMAC: "02:00:00:00:00:01",
            ssid: "Cafe", ssidSource: .app, interfaces: ["en0", "lo0"], addresses: homeAddresses
        )
        let grants = [grant(.all, until: 600), grant(.ports(.tcp, [PortRange(5173)]), until: 600)]
        let atCafe = Policy.evaluate(config: config(.alwaysBlock), snapshot: cafe, runtime: runtime(grants: grants), now: t0)
        #expect(atCafe.posture == .blocked(.alwaysBlockMode))
        #expect(atCafe.rules?.allow == [])
        // ネットワークが不明な一時開放（古いデーモンが作ったもの）はどこでも効かない
        let unbound = TemporaryGrant(scope: .all, createdAt: t0, expiresAt: t0.addingTimeInterval(600), network: nil)
        #expect(Policy.evaluate(config: config(.alwaysBlock), snapshot: wifi(ssid: nil), runtime: runtime(grants: [unbound]), now: t0).posture == .blocked(.alwaysBlockMode))
        // 別のネットワークだと分かったら失効させる。つながっていない間は判断しない
        #expect(Policy.staleGrants(grants + [unbound], snapshot: cafe) == grants + [unbound])
        #expect(Policy.staleGrants(grants, snapshot: wifi(ssid: "HomeNet")) == [])
        #expect(Policy.staleGrants(grants, snapshot: .empty) == [])
    }

    @Test("アドレスが無ければ、信頼済みでも開ける範囲はない")
    func trustedWithoutAddresses() {
        let linkLocalOnly = [InterfaceAddress(address: "169.254.10.20", prefixLength: 16), InterfaceAddress(address: "fe80::1", prefixLength: 64)]
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: wifi(ssid: "HomeNet", addresses: linkLocalOnly), runtime: runtime(), now: t0)
        #expect(d.posture == .open(.trusted(name: "Home")))
        #expect(d.rules?.openNetworks == [])
    }
}

@Suite("CIDR")
struct CIDRTests {
    @Test("ネットワーク部を残す")
    func network() {
        #expect(CIDR.network(address: "192.168.11.11", prefixLength: 24) == "192.168.11.0/24")
        #expect(CIDR.network(address: "10.1.2.3", prefixLength: 20) == "10.1.0.0/20")
        #expect(CIDR.network(address: "2001:db8:1:2:aaaa:bbbb:cccc:dddd", prefixLength: 64) == "2001:db8:1:2::/64")
        #expect(CIDR.network(address: "192.168.1.1", prefixLength: 33) == nil)
        #expect(CIDR.network(address: "nope", prefixLength: 24) == nil)
    }

    @Test("ネットマスクからプレフィックス長")
    func prefixLength() {
        #expect(CIDR.prefixLength(mask: [255, 255, 255, 0]) == 24)
        #expect(CIDR.prefixLength(mask: [255, 255, 240, 0]) == 20)
        #expect(CIDR.prefixLength(mask: [255, 255, 255, 255]) == 32)
        #expect(CIDR.prefixLength(mask: Array(repeating: 255, count: 8) + Array(repeating: 0, count: 8)) == 64)
    }

    @Test("リンクローカルの判定")
    func linkLocal() {
        #expect(InterfaceAddress(address: "fe80::1", prefixLength: 64).isLinkLocal)
        #expect(InterfaceAddress(address: "febf::1", prefixLength: 64).isLinkLocal)
        #expect(InterfaceAddress(address: "169.254.1.2", prefixLength: 16).isLinkLocal)
        #expect(!InterfaceAddress(address: "fec0::1", prefixLength: 64).isLinkLocal)
        #expect(!InterfaceAddress(address: "192.168.1.2", prefixLength: 24).isLinkLocal)
    }

    @Test("古い版の NetworkSnapshot（addresses なし）も読める")
    func decodesOldSnapshot() throws {
        let json = #"{"isWiFi":true,"ssidSource":"app","interfaces":["en0"],"primaryInterface":"en0"}"#
        let s = try JSONDecoder().decode(NetworkSnapshot.self, from: Data(json.utf8))
        #expect(s.addresses == [])
        #expect(s.networkKey == NetworkKey(interface: "en0", gatewayIP: nil, gatewayMAC: nil))
    }
}

@Suite("Config.validationErrors")
struct ConfigValidationTests {
    @Test("pf に埋め込む値の不正を拒否する")
    func rejectsInjection() {
        var c = Config.default
        c.exemptInterfacePrefixes = ["utun", "en0 all\npass in all"]
        c.alwaysAllow = [PortRule(proto: .tcp, ports: PortRange(0), source: "any; pass", note: "")]
        c.trustedNetworks = [TrustedNetwork(name: "x", ssid: nil, gatewayMACs: ["zz"], match: .ssidOnly, learnGatewayOnFirstUse: false)]
        #expect(c.validationErrors().count == 5)
    }

    @Test("既定値は有効、古い設定ファイル（項目欠け）も読める")
    func defaultsAndMigration() throws {
        #expect(Config.default.validationErrors() == [])
        let old = try JSONDecoder().decode(Config.self, from: Data(#"{"mode":"alwaysBlock"}"#.utf8))
        #expect(old.mode == .alwaysBlock)
        #expect(old.exemptInterfacePrefixes == ["utun"])
    }
}
