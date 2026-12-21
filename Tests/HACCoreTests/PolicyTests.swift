import Foundation
import Testing
@testable import HACCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let homeMAC = "00:11:22:33:44:55"

private func wifi(ssid: String?, mac: String? = homeMAC) -> NetworkSnapshot {
    NetworkSnapshot(
        primaryInterface: "en0", isWiFi: true, gatewayIP: "192.168.1.1", gatewayMAC: mac,
        ssid: ssid, ssidSource: ssid == nil ? .unknown : .app, interfaces: ["en0", "lo0", "utun3"]
    )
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

private func runtime(joinedAt: Date = t0, cancelled: Bool = false, grants: [TemporaryGrant] = []) -> RuntimeState {
    RuntimeState(joinedAt: joinedAt, pendingCancelled: cancelled, grants: grants)
}

@Suite("Policy.evaluate")
struct PolicyTests {
    @Test("信頼モード: 信頼済み Wi-Fi なら主インターフェースだけ開放、それ以外は遮断")
    func trustedOpensPrimaryOnly() {
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: wifi(ssid: "HomeNet"), runtime: runtime(), now: t0)
        #expect(d.posture == .open(.trusted(name: "Home")))
        #expect(d.rules?.openInterfaces == ["en0"])
        #expect(d.rules?.exemptInterfaces == ["utun3"])
        #expect(d.rules?.openAll == false)
    }

    @Test("信頼モード: SSID が同じでもゲートウェイ MAC が違えば遮断（偽 AP）")
    func spoofedSSIDBlocked() {
        let d = Policy.evaluate(config: config(.trustedNetworks), snapshot: wifi(ssid: "HomeNet", mac: "02:00:00:00:00:01"), runtime: runtime(), now: t0)
        #expect(d.posture == .blocked(.untrustedNetwork))
        #expect(d.rules?.openInterfaces == [])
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
        #expect(pending.rules?.openInterfaces == [])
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
        let grant = TemporaryGrant(scope: .all, createdAt: t0, expiresAt: t0.addingTimeInterval(600))
        let open = Policy.evaluate(config: c, snapshot: wifi(ssid: "HomeNet"), runtime: runtime(grants: [grant]), now: t0)
        #expect(open.posture == .open(.temporary(until: t0.addingTimeInterval(600))))
        #expect(open.rules?.openAll == true)
    }

    @Test("ポート指定の一時許可は遮断のまま allow に入り、期限切れは無視される")
    func portGrants() {
        let live = TemporaryGrant(scope: .ports(.tcp, [PortRange(5173)]), createdAt: t0, expiresAt: t0.addingTimeInterval(60))
        let dead = TemporaryGrant(scope: .ports(.tcp, [PortRange(3000)]), createdAt: t0, expiresAt: t0)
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
