import Foundation
import HACCore

/// 状態はすべてメインキューからだけ触る。
final class Daemon {
    static let version = HACVersion.semver

    private let backend: PFBackend
    private let store: ConfigStore
    private let dryRun: Bool

    private var config: Config
    private var snapshot = NetworkSnapshot.empty
    private var systemSSID: String?
    private var fingerprint = ""
    private var generation = 0
    private var joinedAt = Date()
    private var pendingCancelled = false
    private var reportedSSID: (generation: Int, ssid: String?)?
    private var grants: [TemporaryGrant] = []
    private var posture: Posture = .blocked(.noNetwork)
    private var appliedRules: String?
    private var applied = false
    private var health = PFHealth.unknown
    private var lastError: String?
    private var events: [Event] = []
    private var listenerCache: (at: Date, value: [Listener])?
    private var timers: [DispatchSourceTimer] = []

    init(backend: PFBackend, store: ConfigStore, dryRun: Bool) {
        self.backend = backend
        self.store = store
        self.dryRun = dryRun
        switch store.load() {
        case .success(let loaded):
            config = loaded
        case .failure(let error):
            // 壊れた設定で開放側に倒れないよう、デフォルト（信頼ネットワークなし＝遮断）で起動する。
            config = .default
            log("設定を読めないためデフォルトで起動しました: \(error)")
        }
    }

    func start() {
        log("hacd \(Daemon.version) 起動\(dryRun ? "（動作確認モード）" : "")")
        refreshSnapshot(reason: "起動")
        verify()
        schedule(every: 2) { [weak self] in self?.reevaluate() }
        schedule(every: 30) { [weak self] in self?.refreshSnapshot(reason: nil) }
        schedule(every: 10) { [weak self] in self?.verify() }
    }

    func networkChanged() {
        refreshSnapshot(reason: "ネットワーク変更")
    }

    // MARK: - 状態更新

    private func refreshSnapshot(reason: String?) {
        let probed = SystemProbe.snapshot()
        let newFingerprint = probed.snapshot.fingerprint(systemSSID: probed.systemSSID)
        if newFingerprint != fingerprint {
            fingerprint = newFingerprint
            generation += 1
            joinedAt = Date()
            pendingCancelled = false
            reportedSSID = nil
            let s = probed.snapshot
            log("ネットワーク: \(s.primaryInterface ?? "なし") gw=\(s.gatewayIP ?? "-") mac=\(s.gatewayMAC ?? "-") ssid=\(s.ssid ?? "不明")\(reason.map { "（\($0)）" } ?? "")")
        }
        systemSSID = probed.systemSSID
        snapshot = mergedSnapshot(probed.snapshot)
        reevaluate()
    }

    private func mergedSnapshot(_ base: NetworkSnapshot) -> NetworkSnapshot {
        guard base.ssid == nil, let report = reportedSSID, report.generation == generation, let ssid = report.ssid else { return base }
        var merged = base
        merged.ssid = ssid
        merged.ssidSource = .app
        return merged
    }

    private func reevaluate() {
        let now = Date()
        let expired = grants.filter { $0.expiresAt <= now }
        if !expired.isEmpty {
            grants.removeAll { $0.expiresAt <= now }
            expired.forEach { log("一時開放が終了: \(Describe.grant($0, now: $0.expiresAt))") }
        }

        let decision = Policy.evaluate(
            config: config,
            snapshot: snapshot,
            runtime: RuntimeState(joinedAt: joinedAt, pendingCancelled: pendingCancelled, grants: grants),
            now: now
        )

        if let learn = decision.learn, let idx = config.trustedNetworks.firstIndex(where: { $0.id == learn.networkID }) {
            var updated = config
            updated.trustedNetworks[idx].gatewayMACs.append(learn.mac)
            if persist(updated) { log("\(updated.trustedNetworks[idx].name) のゲートウェイ MAC を記録: \(learn.mac)") }
        }

        if !samePostureKind(decision.posture, posture) {
            log("状態: \(Describe.posture(decision.posture, now: now))")
        }
        posture = decision.posture

        let rules = decision.rules.map(PFRules.render)
        apply(rules: rules, force: false)
    }

    private func apply(rules: String?, force: Bool) {
        guard force || rules != appliedRules || !applied else { return }
        do {
            if let rules {
                try backend.apply(rules: rules)
            } else {
                try backend.remove()
            }
            appliedRules = rules
            applied = true
            lastError = nil
        } catch {
            applied = false
            if lastError != "\(error)" { log("遮断ルールの適用に失敗: \(error)") }
            lastError = "\(error)"
        }
    }

    /// 他のプロセスが pf.conf を読み直すなどしてアンカーが消えていたら入れ直す。
    private func verify() {
        health = backend.health()
        guard applied else { return }
        let broken = appliedRules != nil && (!health.enabled || !health.anchorLoaded)
        if broken {
            log("遮断ルールが外れていたので入れ直します（遮断機能: \(health.enabled ? "動作中" : "停止中")、ルール: \(health.anchorLoaded ? "あり" : "なし")）")
            apply(rules: appliedRules, force: true)
            health = backend.health()
        }
        if appliedRules != nil && !health.anchorPointPresent && lastError == nil {
            lastError = "macOS の遮断設定ファイル /etc/pf.conf に、追加ルールを読み込む記述（anchor \"com.apple/*\"）がありません。"
            log(lastError!)
        }
    }

    private func persist(_ newConfig: Config) -> Bool {
        do {
            try store.save(newConfig)
            config = newConfig
            return true
        } catch {
            log("設定の保存に失敗: \(error)")
            return false
        }
    }

    // MARK: - リクエスト

    func handle(_ request: Request, uid: uid_t) -> Response {
        let result: Result<Void, PFError> = {
            switch request {
            case .status:
                return .success(())
            case .setConfig(let newConfig):
                let errors = newConfig.validationErrors()
                guard errors.isEmpty else { return .failure(PFError(description: errors.joined(separator: "\n"))) }
                guard persist(newConfig) else { return .failure(PFError(description: "設定を保存できませんでした")) }
                log("設定を更新（ユーザー番号 \(uid)）")
                return .success(())
            case .grant(let req):
                guard req.seconds > 0, req.seconds <= 24 * 3600 else { return .failure(PFError(description: "時間は 24 時間以内にしてください")) }
                if case .ports(_, let ranges) = req.scope, ranges.isEmpty || !ranges.allSatisfy(\.isValid) {
                    return .failure(PFError(description: "ポートが不正です"))
                }
                let now = Date()
                let grant = TemporaryGrant(scope: req.scope, createdAt: now, expiresAt: now.addingTimeInterval(req.seconds))
                grants.append(grant)
                log("一時開放（ユーザー番号 \(uid)）: \(Describe.grant(grant, now: now))")
                return .success(())
            case .revokeGrants:
                if !grants.isEmpty { log("一時開放をすべて取り消し（ユーザー番号 \(uid)）") }
                grants = []
                return .success(())
            case .cancelPendingOpen:
                pendingCancelled = true
                log("遅延開放をキャンセル（ユーザー番号 \(uid)）")
                return .success(())
            case .reportWiFi(let report):
                acceptReport(report)
                return .success(())
            case .trustCurrent(let name, let match):
                return trustCurrent(name: name, match: match, uid: uid)
            }
        }()
        reevaluate()
        switch result {
        case .success: return .status(status())
        case .failure(let error): return .error(error.description)
        }
    }

    private func acceptReport(_ report: WiFiReport) {
        guard report.generation == generation, report.interface == snapshot.primaryInterface, systemSSID == nil else { return }
        let previous = reportedSSID?.ssid
        if let prev = reportedSSID, prev.generation == generation, previous != report.ssid {
            // 同じゲートウェイのまま SSID だけ変わった：別ネットワークとして扱い直す。
            generation += 1
            joinedAt = Date()
            pendingCancelled = false
            log("SSID が変化: \(previous ?? "不明") → \(report.ssid ?? "不明")")
        }
        reportedSSID = (generation, report.ssid)
        snapshot = mergedSnapshot(snapshotWithoutReport())
    }

    private func snapshotWithoutReport() -> NetworkSnapshot {
        guard snapshot.ssidSource == .app else { return snapshot }
        var base = snapshot
        base.ssid = nil
        base.ssidSource = .unknown
        return base
    }

    private func trustCurrent(name: String, match: TrustMatch, uid: uid_t) -> Result<Void, PFError> {
        let ssid = snapshot.ssid
        let mac = snapshot.gatewayMAC
        switch match {
        case .ssidAndGateway, .ssidOnly:
            guard ssid != nil else { return .failure(PFError(description: "SSID が分かりません。アプリに位置情報の権限を与えてください。")) }
        case .gatewayOnly:
            break
        }
        switch match {
        case .ssidAndGateway, .gatewayOnly:
            guard mac != nil else { return .failure(PFError(description: "ゲートウェイの MAC アドレスが取れません")) }
        case .ssidOnly:
            break
        }
        let entry = TrustedNetwork(
            name: name.isEmpty ? (ssid ?? mac ?? "ネットワーク") : name,
            ssid: ssid,
            gatewayMACs: [mac].compactMap { $0 },
            match: match,
            learnGatewayOnFirstUse: false
        )
        var updated = config
        updated.trustedNetworks.append(entry)
        guard persist(updated) else { return .failure(PFError(description: "設定を保存できませんでした")) }
        log("現在のネットワークを信頼に追加（ユーザー番号 \(uid)）: \(entry.name) [\(Describe.match(match))]")
        return .success(())
    }

    private func status() -> Status {
        let now = Date()
        let listeners: [Listener] = {
            if let cache = listenerCache, now.timeIntervalSince(cache.at) < 3 { return cache.value }
            let value = SystemProbe.listeners()
            listenerCache = (now, value)
            return value
        }()
        var pf = health
        pf.lastError = lastError
        return Status(
            version: Daemon.version,
            dryRun: dryRun,
            config: config,
            posture: posture,
            snapshot: snapshot,
            generation: generation,
            joinedAt: joinedAt,
            grants: grants.filter { $0.expiresAt > now },
            listeners: listeners,
            pf: pf,
            rules: appliedRules,
            events: events
        )
    }

    // MARK: - ユーティリティ

    private func samePostureKind(_ a: Posture, _ b: Posture) -> Bool {
        switch (a, b) {
        case (.pendingOpen(let n1, _), .pendingOpen(let n2, _)): return n1 == n2
        case (.open(.temporary), .open(.temporary)): return true
        default: return a == b
        }
    }

    private func log(_ message: String) {
        let event = Event(at: Date(), message: message)
        events = Array((events + [event]).suffix(200))
        FileHandle.standardError.write(Data("[\(ISO8601DateFormatter().string(from: event.at))] \(message)\n".utf8))
    }

    private func schedule(every seconds: Double, _ block: @escaping () -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler(handler: block)
        timer.resume()
        timers.append(timer)
    }
}
