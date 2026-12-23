import CoreWLAN
import Foundation
import HACCore

/// 現在のネットワーク状態を集める（副作用: 外部コマンド実行）。
enum SystemProbe {
    /// fresh: ゲートウェイの ARP キャッシュを捨ててから引き直す。スリープ復帰やネットワークの変化のあとは、
    /// 前のネットワークのゲートウェイ MAC がキャッシュに残っていて、信頼済みと誤判定しうるため。
    static func snapshot(fresh: Bool) -> (snapshot: NetworkSnapshot, systemSSID: String?) {
        let interfaces = upInterfaces()
        let route4 = Parsers.defaultRoute(Shell.run("/sbin/route", ["-n", "get", "default"]).stdout)
        let route = route4.interface != nil
            ? route4
            : Parsers.defaultRoute(Shell.run("/sbin/route", ["-n", "get", "-inet6", "default"]).stdout)
        let primary = route.interface.flatMap { interfaces.contains($0) ? $0 : nil }
        if fresh, let gateway = route.gateway, !gateway.contains(":") {
            _ = Shell.run("/usr/sbin/arp", ["-d", gateway])
        }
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
            interfaces: interfaces,
            addresses: primary.map(addresses) ?? []
        )
        return (snapshot, systemSSID)
    }

    /// インターフェースに付いた IPv4 / IPv6 アドレスとプレフィックス長。
    static func addresses(of interface: String) -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        return sequence(first: first, next: { $0.pointee.ifa_next })
            .filter { String(cString: $0.pointee.ifa_name) == interface }
            .compactMap { entry -> InterfaceAddress? in
                guard let addr = entry.pointee.ifa_addr, let mask = entry.pointee.ifa_netmask else { return nil }
                switch Int32(addr.pointee.sa_family) {
                case AF_INET:
                    let a = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
                    let m = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
                    return CIDR.string(a).map { InterfaceAddress(address: $0, prefixLength: CIDR.prefixLength(mask: m)) }
                case AF_INET6:
                    let a = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
                    let m = mask.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
                    return CIDR.string(a).map { InterfaceAddress(address: $0, prefixLength: CIDR.prefixLength(mask: m)) }
                default:
                    return nil
                }
            }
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
