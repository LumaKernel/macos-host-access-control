import Foundation

/// 外部コマンド出力のパーサ。どれも純粋関数でテスト対象。
public enum Parsers {
    public struct DefaultRoute: Equatable, Sendable {
        public var gateway: String?
        public var interface: String?
    }

    /// `route -n get default` の出力。
    public static func defaultRoute(_ output: String) -> DefaultRoute {
        let pairs = output.split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        let dict = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        return DefaultRoute(gateway: dict["gateway"], interface: dict["interface"])
    }

    /// `arp -n <ip>` の出力から MAC を取る。"-- no entry" や "(incomplete)" なら nil。
    public static func arpMAC(_ output: String) -> String? {
        guard let range = output.range(of: " at ") else { return nil }
        let rest = output[range.upperBound...]
        let token = rest.split(separator: " ").first.map(String.init) ?? ""
        return MAC.normalize(token)
    }

    /// `ndp -an` の出力から、指定した近隣アドレスの MAC を取る。
    public static func ndpMAC(_ output: String, neighbor: String) -> String? {
        output.split(separator: "\n")
            .map { $0.split(separator: " ", omittingEmptySubsequences: true).map(String.init) }
            .first { $0.count >= 2 && $0[0] == neighbor }
            .flatMap { MAC.normalize($0[1]) }
    }

    /// EUI-64 形式の IPv6 アドレス（fe80::211:22ff:fe33:4455 など）から MAC を復元する。
    /// ルーターがランダムなインターフェース ID を使っていれば nil。
    public static func macFromEUI64(_ address: String) -> String? {
        let bare = address.split(separator: "%").first.map(String.init) ?? address
        var raw = in6_addr()
        guard inet_pton(AF_INET6, bare, &raw) == 1 else { return nil }
        let b = withUnsafeBytes(of: raw) { Array($0) }
        guard b[11] == 0xFF, b[12] == 0xFE else { return nil }
        return [b[8] ^ 0x02, b[9], b[10], b[13], b[14], b[15]].map { String(format: "%02x", $0) }.joined(separator: ":")
    }

    /// `lsof -nP -iTCP -sTCP:LISTEN -F pcn` の出力。
    public static func lsofListeners(_ output: String) -> [Listener] {
        struct Acc {
            var pid: Int?
            var command: String = ""
            var listeners: [Listener] = []
        }
        let acc = output.split(separator: "\n").reduce(into: Acc()) { acc, line in
            guard let tag = line.first else { return }
            let value = String(line.dropFirst())
            switch tag {
            case "p":
                acc.pid = Int(value)
                acc.command = ""
            case "c":
                acc.command = value
            case "n":
                guard let pid = acc.pid, let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { return }
                acc.listeners.append(Listener(pid: pid, command: acc.command, address: String(value[..<colon]), port: port))
            default:
                return
            }
        }
        // 同じソケットが IPv4/IPv6 や複数 fd で重複するので畳む。
        return Array(Set(acc.listeners)).sorted { ($0.port, $0.pid, $0.address) < ($1.port, $1.pid, $1.address) }
    }

    /// `pfctl -E` の出力（stderr）から参照トークンを取る。
    public static func pfToken(_ output: String) -> String? {
        output.split(separator: "\n")
            .first { $0.hasPrefix("Token") }
            .flatMap { $0.split(separator: ":").last }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.isEmpty || !$0.allSatisfy(\.isNumber) ? nil : $0 }
    }

    /// `pfctl -s info` の出力から有効か判定する。
    public static func pfEnabled(_ output: String) -> Bool {
        output.split(separator: "\n").contains { $0.hasPrefix("Status: Enabled") }
    }

    /// `pfctl -sr`（メインルールセット）に com.apple のアンカー点があるか。
    public static func hasAppleAnchorPoint(_ output: String) -> Bool {
        output.split(separator: "\n").contains { $0.hasPrefix("anchor \"com.apple/*\"") }
    }

    public struct RuleCounter: Equatable, Sendable {
        public var rule: String
        public var packets: Int
    }

    /// `pfctl -a <anchor> -vsr` の出力。ルール行の次の "[ Evaluations: ... Packets: N ..." を対応させる。
    public static func ruleCounters(_ output: String) -> [RuleCounter] {
        let lines = output.split(separator: "\n").map(String.init)
        return lines.indices.compactMap { i -> RuleCounter? in
            let line = lines[i]
            guard !line.hasPrefix(" "), !line.hasPrefix("["), i + 1 < lines.count else { return nil }
            let stats = lines[i + 1].trimmingCharacters(in: .whitespaces)
            guard stats.hasPrefix("[") else { return nil }
            let tokens = stats.split(whereSeparator: { $0 == " " || $0 == "[" || $0 == "]" }).map(String.init)
            guard let idx = tokens.firstIndex(of: "Packets:"), idx + 1 < tokens.count, let packets = Int(tokens[idx + 1]) else { return nil }
            return RuleCounter(rule: line, packets: packets)
        }
    }

    /// `networksetup -listpreferredwirelessnetworks en0` の出力。
    public static func preferredNetworks(_ output: String) -> [String] {
        output.split(separator: "\n")
            .dropFirst()
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// "10m" / "1h" / "30s" / "90"（分）を秒に。
    public static func duration(_ text: String) -> TimeInterval? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard let last = t.last else { return nil }
        let (numberPart, multiplier): (Substring, Double) = {
            switch last {
            case "s": return (t.dropLast(), 1)
            case "m": return (t.dropLast(), 60)
            case "h": return (t.dropLast(), 3600)
            default: return (Substring(t), 60)
            }
        }()
        guard let n = Double(numberPart), n > 0, n * multiplier <= 24 * 3600 else { return nil }
        return n * multiplier
    }
}
