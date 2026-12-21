import Foundation
import HACCore

protocol PFBackend: AnyObject {
    /// アンカーにルールを読み込み、pf を有効化する（参照トークンを保持）。
    func apply(rules: String) throws
    /// アンカーを空にし、有効化の参照を手放す。
    func remove() throws
    /// 実際の pf の状態。最後に適用したときと食い違っていれば anchorLoaded = false。
    func health() -> PFHealth
}

struct PFError: Error, CustomStringConvertible {
    let description: String
}

/// pfctl を直接叩く本番用。
final class PfctlBackend: PFBackend {
    private let pfctl = "/sbin/pfctl"
    private var token: String?
    /// 適用直後に pfctl が報告したルール本数。pfctl は重複除去などで本数を変えるので、自前で数えず実測を基準にする。
    private var loadedCount: Int?

    func apply(rules: String) throws {
        let load = Shell.run(pfctl, ["-a", PFRules.anchor, "-f", "-"], stdin: rules)
        guard load.status == 0 else { throw PFError(description: "pfctl -f 失敗: \(load.combined.trimmingCharacters(in: .whitespacesAndNewlines))") }
        loadedCount = Parsers.ruleCounters(Shell.run(pfctl, ["-a", PFRules.anchor, "-vsr"]).stdout).count
        if token == nil || !Parsers.pfEnabled(Shell.run(pfctl, ["-s", "info"]).combined) {
            let enable = Shell.run(pfctl, ["-E"])
            guard let t = Parsers.pfToken(enable.combined) else {
                throw PFError(description: "pfctl -E 失敗: \(enable.combined.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            if let old = token, old != t { _ = Shell.run(pfctl, ["-X", old]) }
            token = t
        }
    }

    func remove() throws {
        let flush = Shell.run(pfctl, ["-a", PFRules.anchor, "-F", "rules"])
        loadedCount = nil
        if let t = token {
            _ = Shell.run(pfctl, ["-X", t])
            token = nil
        }
        guard flush.status == 0 else { throw PFError(description: "pfctl -F 失敗: \(flush.combined)") }
    }

    func health() -> PFHealth {
        let enabled = Parsers.pfEnabled(Shell.run(pfctl, ["-s", "info"]).combined)
        let anchorPoint = Parsers.hasAppleAnchorPoint(Shell.run(pfctl, ["-sr"]).stdout)
        let counters = Parsers.ruleCounters(Shell.run(pfctl, ["-a", PFRules.anchor, "-vsr"]).stdout)
        let loaded = loadedCount.map { $0 > 0 && $0 == counters.count } ?? counters.isEmpty
        let blocked = counters.filter { $0.rule.hasPrefix("block") }.map(\.packets).reduce(0, +)
        return PFHealth(enabled: enabled, anchorPointPresent: anchorPoint, anchorLoaded: loaded, blockedPackets: blocked, lastError: nil)
    }
}

/// root なしで動作確認するためのもの。ルールは記録するだけ。
final class DryRunBackend: PFBackend {
    private var loaded: String?
    private var lastApplied: String?

    func apply(rules: String) throws {
        lastApplied = rules
        loaded = rules
    }

    func remove() throws {
        loaded = nil
    }

    func health() -> PFHealth {
        PFHealth(enabled: loaded != nil, anchorPointPresent: true, anchorLoaded: loaded == lastApplied, blockedPackets: 0, lastError: nil)
    }
}
