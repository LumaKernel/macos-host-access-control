import CoreWLAN
import Foundation
import HACCore

/// 現在のネットワーク状態を集める（副作用: 外部コマンド実行）。
enum SystemProbe {
    static func snapshot() -> (snapshot: NetworkSnapshot, systemSSID: String?) {
        let interfaces = upInterfaces()
        let route4 = Parsers.defaultRoute(Shell.run("/sbin/route", ["-n", "get", "default"]).stdout)
        let route = route4.interface != nil
            ? route4
            : Parsers.defaultRoute(Shell.run("/sbin/route", ["-n", "get", "-inet6", "default"]).stdout)
        let primary = route.interface.flatMap { interfaces.contains($0) ? $0 : nil }
        let gatewayMAC = route.gateway.flatMap(lookupMAC) ?? {
            // IPv4 で取れなければ、同じインターフェースの IPv6 デフォルトゲートウェイから引く。
            let route6 = Parsers.defaultRoute(Shell.run("/sbin/route", ["-n", "get", "-inet6", "default"]).stdout)
            guard route6.interface == primary, let gw6 = route6.gateway else { return nil }
            return lookupMAC(gw6) ?? Parsers.macFromEUI64(gw6)
        }()
        let wifiNames = Set(CWWiFiClient.shared().interfaceNames() ?? [])
        let isWiFi = primary.map(wifiNames.contains) ?? false
        let systemSSID = isWiFi ? primary.flatMap { CWWiFiClient.shared().interface(withName: $0)?.ssid() } : nil

        let snapshot = NetworkSnapshot(
            primaryInterface: primary,
            isWiFi: isWiFi,
            gatewayIP: route.gateway,
            gatewayMAC: gatewayMAC,
            ssid: systemSSID,
            ssidSource: systemSSID == nil ? .unknown : .system,
            interfaces: interfaces
        )
        return (snapshot, systemSSID)
    }

    static func lookupMAC(_ gateway: String) -> String? {
        if gateway.contains(":") {
            return Parsers.ndpMAC(Shell.run("/usr/sbin/ndp", ["-an"]).stdout, neighbor: gateway)
        }
        if let mac = Parsers.arpMAC(Shell.run("/usr/sbin/arp", ["-n", gateway]).stdout) { return mac }
        // ARP キャッシュに無ければ 1 回 ping して埋める。
        _ = Shell.run("/sbin/ping", ["-c", "1", "-t", "1", "-q", gateway])
        return Parsers.arpMAC(Shell.run("/usr/sbin/arp", ["-n", gateway]).stdout)
    }

    static func upInterfaces() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        let names = sequence(first: first, next: { $0.pointee.ifa_next })
            .filter { (Int32($0.pointee.ifa_flags) & IFF_UP) != 0 }
            .map { String(cString: $0.pointee.ifa_name) }
        return Array(Set(names)).sorted()
    }

    static func listeners() -> [Listener] {
        Parsers.lsofListeners(Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]).stdout)
    }
}
