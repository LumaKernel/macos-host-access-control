import Foundation
import HACCore

// 使い方:
//   hacd                                  本番（root で LaunchDaemon として起動）
//   hacd --dry-run --socket P --state-dir D   root なしの動作確認（pf は触らない）
//
// SIGTERM ではルールを外さない（デーモンが止まっても遮断が続く fail-closed）。
// 外すのは uninstall スクリプトの責務。

let args = CommandLine.arguments
func option(_ name: String) -> String? {
    args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
}

let dryRun = args.contains("--dry-run")
let socketPath = option("--socket") ?? IPCPaths.defaultSocket
let stateDir = option("--state-dir") ?? "/Library/Application Support/HostAccessControl"

guard dryRun || getuid() == 0 else {
    FileHandle.standardError.write(Data("hacd は root で実行してください（動作確認は --dry-run）\n".utf8))
    exit(1)
}

let backend: PFBackend = dryRun ? DryRunBackend() : PfctlBackend()
let daemon = Daemon(backend: backend, store: ConfigStore(directory: URL(fileURLWithPath: stateDir)), dryRun: dryRun)
let watcher = NetworkWatcher(onSignal: { daemon.linkSignal($0) }, onChange: { daemon.networkChanged() })
let power = PowerWatcher(willSleep: { daemon.prepareForSleep() }, didWake: { daemon.didWake() })
daemon.identityProvider = { watcher.identity() }
let server = SocketServer(path: socketPath) { request, uid in daemon.handle(request, uid: uid) }

signal(SIGPIPE, SIG_IGN)
do {
    try server.start()
} catch {
    FileHandle.standardError.write(Data("ソケットを開けません: \(error)\n".utf8))
    exit(1)
}
watcher.start()
power.start()
daemon.start()
RunLoop.main.run()
