import CoreLocation
import CoreWLAN
import Foundation
import HACCore

struct VisibleNetwork: Identifiable, Hashable {
    var ssid: String
    var rssi: Int?
    var isPreferred: Bool
    var id: String { ssid }
}

/// SSID の取得には位置情報の権限が要る（macOS 14 以降）。権限がなければ SSID は nil になる。
@MainActor
final class WiFiService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var authorization: CLAuthorizationStatus
    @Published private(set) var networks: [VisibleNetwork] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanError: String?

    private let manager = CLLocationManager()

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    var isAuthorized: Bool {
        if Demo.isOn { return true }
        switch authorization {
        case .authorizedAlways, .authorized: return true
        case .notDetermined, .restricted, .denied: return false
        @unknown default: return false
        }
    }

    func requestAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.authorization = status }
    }

    func currentSSID(interface: String) -> String? {
        CWWiFiClient.shared().interface(withName: interface)?.ssid()
    }

    var wifiInterfaceName: String? {
        CWWiFiClient.shared().interface()?.interfaceName
    }

    /// 周囲の Wi-Fi と、登録済み（優先）ネットワークをまとめる。
    func scan() {
        guard !scanning else { return }
        if Demo.isOn {
            networks = Demo.networks
            return
        }
        scanning = true
        scanError = nil
        let iface = wifiInterfaceName
        Task.detached {
            let preferred = iface.map { name -> [String] in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
                process.arguments = ["-listpreferredwirelessnetworks", name]
                let pipe = Pipe()
                process.standardOutput = pipe
                guard (try? process.run()) != nil else { return [] }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return Parsers.preferredNetworks(String(decoding: data, as: UTF8.self))
            } ?? []

            let scanResult: Result<[(String, Int)], Error> = Result {
                guard let wifi = CWWiFiClient.shared().interface() else { return [] }
                return try wifi.scanForNetworks(withName: nil).compactMap { net in net.ssid.map { ($0, net.rssiValue) } }
            }
            await MainActor.run {
                let scanned = (try? scanResult.get()) ?? []
                let strongest = Dictionary(scanned, uniquingKeysWith: max)
                let preferredSet = Set(preferred)
                let names = Set(strongest.keys).union(preferredSet)
                self.networks = names
                    .map { VisibleNetwork(ssid: $0, rssi: strongest[$0], isPreferred: preferredSet.contains($0)) }
                    .sorted { ($0.rssi ?? -999, $1.ssid) > ($1.rssi ?? -999, $0.ssid) }
                if case .failure(let error) = scanResult { self.scanError = "スキャン失敗: \(error.localizedDescription)" }
                self.scanning = false
            }
        }
    }
}
