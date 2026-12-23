import Foundation
import HACCore
import SystemConfiguration

/// SystemConfiguration の動的ストアを監視する。
/// - onSignal: 通知のたびに待たずに呼ぶ。外部コマンドを使わずに読める手がかり（LinkIdentity）を渡し、変化があれば即遮断させる。
/// - onChange: 切り替え時は通知が続くので、1 秒待ってまとめて呼ぶ。ここで外部コマンドを使ってきちんと調べ直す。
final class NetworkWatcher {
    private var store: SCDynamicStore?
    private let onSignal: (LinkIdentity) -> Void
    private let onChange: () -> Void
    private var pending: DispatchWorkItem?

    init(onSignal: @escaping (LinkIdentity) -> Void, onChange: @escaping () -> Void) {
        self.onSignal = onSignal
        self.onChange = onChange
    }

    func start() {
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            Unmanaged<NetworkWatcher>.fromOpaque(info).takeUnretainedValue().changed()
        }
        guard let store = SCDynamicStoreCreate(nil, "hacd" as CFString, callback, &context) else { return }
        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6", "State:/Network/Interface"] as CFArray
        let patterns = ["State:/Network/Interface/.*/Link", "State:/Network/Interface/.*/AirPort", "State:/Network/Interface/.*/IPv4"] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, patterns)
        let source = SCDynamicStoreCreateRunLoopSource(nil, store, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        self.store = store
    }

    /// 動的ストアから今の手がかりを読む。開始前なら nil。
    func identity() -> LinkIdentity? {
        guard let store else { return nil }
        func value(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
        }
        let global = value("State:/Network/Global/IPv4")
        let primary = global?["PrimaryInterface"] as? String
        let link = primary.flatMap { value("State:/Network/Interface/\($0)/Link") }
        let airport = primary.flatMap { value("State:/Network/Interface/\($0)/AirPort") }
        let ipv4 = primary.flatMap { value("State:/Network/Interface/\($0)/IPv4") }
        return LinkIdentity(
            primaryInterface: primary,
            router: global?["Router"] as? String,
            linkActive: link?["Active"] as? Bool,
            bssid: (airport?["BSSID"] as? Data).map { $0.map { String(format: "%02x", $0) }.joined(separator: ":") },
            ssid: airport?["SSID_STR"] as? String,
            ipv4Addresses: (ipv4?["Addresses"] as? [String]) ?? []
        )
    }

    private func changed() {
        if let identity = identity() { onSignal(identity) }
        pending?.cancel()
        let item = DispatchWorkItem { [onChange] in onChange() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }
}
