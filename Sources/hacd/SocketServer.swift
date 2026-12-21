import Foundation
import HACCore

/// Unix ドメインソケットで 1 行 JSON を受け付ける。処理はメインキューで直列に行う。
final class SocketServer {
    private let path: String
    private let handler: (Request, uid_t) -> Response

    init(path: String, handler: @escaping (Request, uid_t) -> Response) {
        self.path = path
        self.handler = handler
    }

    func start() throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PFError(description: "socket: \(String(cString: strerror(errno)))") }
        unlink(path)
        guard var addr = UnixSocket.makeAddress(path) else { throw PFError(description: "ソケットパスが長すぎます") }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { throw PFError(description: "bind \(path): \(String(cString: strerror(errno)))") }
        // 接続自体は誰でもできるが、操作できるかは getpeereid で判定する。
        chmod(path, 0o666)
        guard listen(fd, 16) == 0 else { throw PFError(description: "listen: \(String(cString: strerror(errno)))") }

        let thread = Thread { [handler] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { continue }
                DispatchQueue.global().async {
                    SocketServer.serve(client: client, handler: handler)
                }
            }
        }
        thread.start()
    }

    private static func serve(client: Int32, handler: @escaping (Request, uid_t) -> Response) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0 else { return }
        guard let line = UnixSocket.readLine(fd: client) else { return }

        let response: Response = {
            guard PeerAuth.isAllowed(uid: uid) else { return .error("権限がありません（管理者ユーザーのみ操作できます）") }
            do {
                let request = try IPCCodec.decoder().decode(Request.self, from: line)
                return DispatchQueue.main.sync { handler(request, uid) }
            } catch {
                return .error("リクエストを解釈できません: \(error)")
            }
        }()
        guard let data = try? IPCCodec.encoder().encode(response) else { return }
        _ = UnixSocket.writeAll(fd: client, data: data + Data([0x0A]))
    }
}

enum PeerAuth {
    static let adminGID: Int32 = 80

    /// root、デーモンと同じユーザー（dry-run 時）、admin グループのユーザーを許可する。
    static func isAllowed(uid: uid_t) -> Bool {
        if uid == 0 || uid == getuid() { return true }
        guard let pw = getpwuid(uid) else { return false }
        var count: Int32 = 64
        var groups = [Int32](repeating: 0, count: Int(count))
        let rc = getgrouplist(pw.pointee.pw_name, Int32(bitPattern: pw.pointee.pw_gid), &groups, &count)
        guard rc != -1 || count > 0 else { return false }
        return groups.prefix(Int(count)).contains(adminGID)
    }
}
