import AppKit
import Foundation
import HACCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var status: Status?
    @Published private(set) var connectionError: String?
    @Published var actionError: String?
    @Published private(set) var now = Date()

    let wifi = WiFiService()
    let notifier = Notifier()
    let helper = HelperInstaller()

    private let client: IPCClient
    private var timer: Timer?
    private var lastReported: (generation: Int, ssid: String)?

    init() {
        client = IPCClient(socketPath: ProcessInfo.processInfo.environment[AppIdentity.socketEnvironment] ?? IPCPaths.defaultSocket)
        if Demo.isOn {
            status = Demo.status(now: now)
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.now = Date() }
            }
            return
        }
        notifier.onCancelPending = { [weak self] in self?.perform(.cancelPendingOpen) }
        notifier.requestAuthorization()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }

    // MARK: - 表示用

    /// 動いているデーモンとアプリのバージョンの食い違い。接続していなければ nil。
    var helperVersion: HelperVersionCheck? {
        status.map { HelperVersionCheck.compare(helperVersion: $0.version) }
    }

    var iconName: String {
        guard connectionError == nil, let status else { return "exclamationmark.shield" }
        if status.pf.lastError != nil || helperVersion != .same { return "exclamationmark.shield" }
        switch status.posture {
        case .disabled: return "shield.slash"
        case .open(.trusted): return "house"
        case .open(.temporary): return "lock.open"
        case .pendingOpen: return "hourglass"
        case .blocked: return "lock.shield"
        }
    }

    var exposedListeners: [Listener] {
        (status?.listeners ?? []).filter(\.isExposed)
    }

    // MARK: - 操作

    func refresh() async {
        now = Date()
        do {
            let s = try await call(.status)
            connectionError = nil
            apply(s)
        } catch {
            connectionError = "\(error)"
            status = nil
        }
    }

    func perform(_ request: Request) {
        if Demo.isOn {
            // デモでは設定の変更だけ画面に反映し、他の操作は無視する。
            if case .setConfig(let config) = request { status = Demo.status(now: now, config: config) }
            return
        }
        Task {
            do {
                apply(try await call(request))
                actionError = nil
            } catch {
                actionError = "\(error)"
            }
        }
    }

    func updateConfig(_ change: (inout Config) -> Void) {
        guard var config = status?.config else { return }
        change(&config)
        perform(.setConfig(config))
    }

    func openTemporarily(minutes: Int, ports: [PortRange]? = nil, proto: IPProto = .tcp) {
        let scope: GrantScope = ports.map { .ports(proto, $0) } ?? .all
        perform(.grant(GrantRequest(scope: scope, seconds: TimeInterval(minutes * 60))))
    }

    private func call(_ request: Request) async throws -> Status {
        let client = self.client
        return try await Task.detached { try client.send(request) }.value
    }

    private func apply(_ s: Status) {
        status = s
        notifier.observe(s)
        reportSSIDIfNeeded(s)
    }

    /// デーモンは root で SSID を読めないことがあるので、位置情報の権限を持つアプリが代わりに報告する。
    private func reportSSIDIfNeeded(_ s: Status) {
        guard s.snapshot.isWiFi, s.snapshot.ssidSource != .system, let iface = s.snapshot.primaryInterface else { return }
        guard let ssid = wifi.currentSSID(interface: iface) else { return }
        if let last = lastReported, last.generation == s.generation, last.ssid == ssid, s.snapshot.ssid == ssid { return }
        lastReported = (s.generation, ssid)
        perform(.reportWiFi(WiFiReport(generation: s.generation, interface: iface, ssid: ssid)))
    }
}
