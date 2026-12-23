import Foundation

public enum IPCPaths {
    public static let defaultSocket = "/var/run/com.lumakernel.hacd.sock"
    public static let daemonLabel = "com.lumakernel.hacd"
}

public struct WiFiReport: Codable, Sendable {
    /// この報告を作るときに見たステータスの世代。世代がずれていたら（ネットワークが変わっていたら）捨てる。
    public var generation: Int
    public var interface: String
    public var ssid: String?

    public init(generation: Int, interface: String, ssid: String?) {
        self.generation = generation
        self.interface = interface
        self.ssid = ssid
    }
}

public struct GrantRequest: Codable, Sendable, Equatable {
    public var scope: GrantScope
    public var seconds: TimeInterval

    public init(scope: GrantScope, seconds: TimeInterval) {
        self.scope = scope
        self.seconds = seconds
    }
}

/// リクエストを追加したら Daemon.handle の switch（網羅性チェック）と CLI（HACCore/CLI.swift の先頭コメント参照）を更新すること。
public enum Request: Codable, Sendable {
    case status
    case setConfig(Config)
    case grant(GrantRequest)
    case revokeGrants
    case cancelPendingOpen
    case reportWiFi(WiFiReport)
    case trustCurrent(name: String, match: TrustMatch)
}

public struct Event: Codable, Sendable, Hashable {
    public var at: Date
    public var message: String

    public init(at: Date, message: String) {
        self.at = at
        self.message = message
    }
}

public struct PFHealth: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var anchorPointPresent: Bool
    public var anchorLoaded: Bool
    /// 遮断ルールに当たったパケット数（アンカー読み込み以降）。
    public var blockedPackets: Int
    public var lastError: String?

    public init(enabled: Bool, anchorPointPresent: Bool, anchorLoaded: Bool, blockedPackets: Int, lastError: String?) {
        self.enabled = enabled
        self.anchorPointPresent = anchorPointPresent
        self.anchorLoaded = anchorLoaded
        self.blockedPackets = blockedPackets
        self.lastError = lastError
    }

    public static let unknown = PFHealth(enabled: false, anchorPointPresent: false, anchorLoaded: false, blockedPackets: 0, lastError: nil)
}

public struct Status: Codable, Sendable {
    public var version: String
    public var dryRun: Bool
    public var config: Config
    public var posture: Posture
    public var snapshot: NetworkSnapshot
    public var generation: Int
    public var joinedAt: Date
    public var grants: [TemporaryGrant]
    public var listeners: [Listener]
    public var pf: PFHealth
    public var rules: String?
    public var events: [Event]

    public init(
        version: String, dryRun: Bool, config: Config, posture: Posture, snapshot: NetworkSnapshot, generation: Int,
        joinedAt: Date, grants: [TemporaryGrant], listeners: [Listener], pf: PFHealth, rules: String?, events: [Event]
    ) {
        self.version = version
        self.dryRun = dryRun
        self.config = config
        self.posture = posture
        self.snapshot = snapshot
        self.generation = generation
        self.joinedAt = joinedAt
        self.grants = grants
        self.listeners = listeners
        self.pf = pf
        self.rules = rules
        self.events = events
    }
}

public enum Response: Codable, Sendable {
    case status(Status)
    case error(String)
}

public enum IPCCodec {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

public enum IPCError: Error, CustomStringConvertible {
    case connect(String)
    case io(String)
    case daemon(String)

    public var description: String {
        switch self {
        case .connect(let m): return "デーモンに接続できません: \(m)"
        case .io(let m): return "通信エラー: \(m)"
        case .daemon(let m): return m
        }
    }
}

/// Unix ドメインソケット上の 1 行 JSON リクエスト / 1 行 JSON レスポンス。
public enum UnixSocket {
    public static func makeAddress(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }

    public static func readLine(fd: Int32, limit: Int = 4 * 1024 * 1024) -> Data? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while buffer.count < limit {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n <= 0 { break }
            buffer.append(contentsOf: chunk[0..<n])
            if let nl = buffer.firstIndex(of: 0x0A) { return buffer.subdata(in: buffer.startIndex..<nl) }
        }
        return buffer.isEmpty ? nil : buffer
    }

    public static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }
}

public struct IPCClient: Sendable {
    public var socketPath: String

    public init(socketPath: String = IPCPaths.defaultSocket) {
        self.socketPath = socketPath
    }

    /// ブロッキング呼び出し。UI からはバックグラウンドで呼ぶこと。
    public func send(_ request: Request) throws -> Status {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw IPCError.connect(String(cString: strerror(errno))) }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard var addr = UnixSocket.makeAddress(socketPath) else { throw IPCError.connect("ソケットパスが長すぎます") }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { throw IPCError.connect("\(socketPath): \(String(cString: strerror(errno)))") }

        let payload = try IPCCodec.encoder().encode(request) + Data([0x0A])
        guard UnixSocket.writeAll(fd: fd, data: payload) else { throw IPCError.io("送信に失敗しました") }
        guard let line = UnixSocket.readLine(fd: fd) else { throw IPCError.io("応答がありません") }
        switch try IPCCodec.decoder().decode(Response.self, from: line) {
        case .status(let status): return status
        case .error(let message): throw IPCError.daemon(message)
        }
    }
}
