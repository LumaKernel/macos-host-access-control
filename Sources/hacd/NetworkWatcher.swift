import Foundation
import SystemConfiguration

/// SystemConfiguration の動的ストアを監視し、ネットワーク構成が変わったらメインキューで通知する。
final class NetworkWatcher {
    private var store: SCDynamicStore?
    private let onChange: () -> Void
    private var pending: DispatchWorkItem?

    init(onChange: @escaping () -> Void) {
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

    /// 切り替え時はイベントが連続するので、少し待ってからまとめて通知する。
    private func changed() {
        pending?.cancel()
        let item = DispatchWorkItem { [onChange] in onChange() }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }
}
