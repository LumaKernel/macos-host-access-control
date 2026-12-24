import Foundation

/// インターフェースに付いたアドレス（主インターフェースのもの）。信頼済みネットワークで開けるのは、このアドレス宛てでサブネット内からの通信だけ。
public struct InterfaceAddress: Codable, Sendable, Hashable {
    public var address: String
    public var prefixLength: Int

    public init(address: String, prefixLength: Int) {
        self.address = address
        self.prefixLength = prefixLength
    }

    public var isIPv6: Bool { address.contains(":") }

    /// サブネット（例: 192.168.1.0/24）。解釈できなければ nil。
    public var subnet: String? { CIDR.network(address: address, prefixLength: prefixLength) }

    /// どのネットワークでも同じになりうるアドレス（fe80::/10 と 169.254.0.0/16）。開放の対象にしない。
    public var isLinkLocal: Bool {
        guard let bytes = CIDR.bytes(address) else { return false }
        return bytes.count == 16 ? (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80) : (bytes[0] == 169 && bytes[1] == 254)
    }
}

/// 一時開放を結びつける「どのネットワークか」。主インターフェースとゲートウェイの IP・MAC。
/// SSID は含めない（アプリからの報告が遅れて届くと、開けた直後に一致しなくなるため）。
public struct NetworkKey: Codable, Sendable, Hashable {
    public var interface: String
    public var gatewayIP: String?
    public var gatewayMAC: String?

    public init(interface: String, gatewayIP: String?, gatewayMAC: String?) {
        self.interface = interface
        self.gatewayIP = gatewayIP
        self.gatewayMAC = gatewayMAC
    }
}

/// SystemConfiguration の動的ストアから外部コマンドなしで読める、ネットワークの手がかり。
/// 最後にきちんと調べたときと少しでも違えば、調べ直すまで遮断する（Daemon.linkSignal）。
public struct LinkIdentity: Equatable, Sendable {
    public var primaryInterface: String?
    public var router: String?
    public var linkActive: Bool?
    public var bssid: String?
    public var ssid: String?
    public var ipv4Addresses: [String]

    public init(primaryInterface: String?, router: String?, linkActive: Bool?, bssid: String?, ssid: String?, ipv4Addresses: [String]) {
        self.primaryInterface = primaryInterface
        self.router = router
        self.linkActive = linkActive
        self.bssid = bssid
        self.ssid = ssid
        self.ipv4Addresses = ipv4Addresses
    }
}

public enum CIDR {
    /// IPv4 なら 4 バイト、IPv6 なら 16 バイト。
    public static func bytes(_ address: String) -> [UInt8]? {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 { return withUnsafeBytes(of: v4) { Array($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, address, &v6) == 1 { return withUnsafeBytes(of: v6) { Array($0) } }
        return nil
    }

    public static func string(_ bytes: [UInt8]) -> String? {
        let family = bytes.count == 4 ? AF_INET : AF_INET6
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let ok = bytes.withUnsafeBytes { raw in inet_ntop(family, raw.baseAddress, &buffer, socklen_t(buffer.count)) != nil }
        guard ok else { return nil }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// アドレスとプレフィックス長から、ネットワーク部だけ残した CIDR を作る。
    public static func network(address: String, prefixLength: Int) -> String? {
        guard let bytes = bytes(address), (0...(bytes.count * 8)).contains(prefixLength) else { return nil }
        let masked = bytes.enumerated().map { index, byte -> UInt8 in
            let bits = max(0, min(8, prefixLength - index * 8))
            return bits == 0 ? 0 : byte & UInt8(truncatingIfNeeded: 0xFF << (8 - bits))
        }
        return string(masked).map { "\($0)/\(prefixLength)" }
    }

    /// ネットマスクのバイト列から、先頭から連続する 1 のビット数を数える。
    public static func prefixLength(mask: [UInt8]) -> Int {
        let bits: [Bool] = mask.flatMap { (byte: UInt8) -> [Bool] in (0..<8).map { (shift: Int) -> Bool in byte & (UInt8(0x80) >> shift) != 0 } }
        return bits.firstIndex(of: false) ?? bits.count
    }
}
