import Foundation
import Testing
@testable import HACCore

@Suite("バージョン")
struct VersionTests {
    @Test("HACVersion.number は正本の VERSION と一致する")
    func matchesVersionFile() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)
        #expect(Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) == HACVersion.number)
    }
}
