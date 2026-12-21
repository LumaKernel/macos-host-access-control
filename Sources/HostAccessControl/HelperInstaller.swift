import AppKit
import Foundation
import HACCore

/// root で動くデーモン（hacd）の導入・削除。管理者パスワードを求めて同梱スクリプトを実行する。
/// スクリプトとパスは scripts/install-helper.sh・scripts/build-app.sh と揃えること。
@MainActor
final class HelperInstaller: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var lastMessage: String?

    static let plistPath = "/Library/LaunchDaemons/\(IPCPaths.daemonLabel).plist"

    var isInstalled: Bool { Demo.isOn || FileManager.default.fileExists(atPath: Self.plistPath) }

    func install() { runScript("install-helper.sh", success: "ヘルパーをインストールしました") }

    func uninstall() { runScript("uninstall-helper.sh", success: "ヘルパーを削除しました（遮断ルールも外しました）") }

    private func runScript(_ name: String, success: String) {
        guard let script = Bundle.main.url(forResource: name, withExtension: nil)?.path else {
            lastMessage = "\(name) がアプリに同梱されていません。scripts/build-app.sh でビルドしたアプリから実行してください。"
            return
        }
        let bundlePath = Bundle.main.bundlePath
        running = true
        Task.detached {
            var errorInfo: NSDictionary?
            let source = "do shell script quoted form of \(Self.literal(script)) & \" \" & quoted form of \(Self.literal(bundlePath)) with administrator privileges"
            let result = NSAppleScript(source: source)?.executeAndReturnError(&errorInfo)
            let message = result != nil ? success : "失敗しました: \(errorInfo?[NSAppleScript.errorMessage] as? String ?? "不明なエラー")"
            await MainActor.run {
                self.lastMessage = message
                self.running = false
            }
        }
    }

    /// AppleScript の文字列リテラルにする。
    nonisolated private static func literal(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
