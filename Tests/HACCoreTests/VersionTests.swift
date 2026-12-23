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

@Suite("ヘルパーとのバージョン比較")
struct HelperVersionCheckTests {
    @Test("同じ・古い・新しい・解釈できない")
    func compare() {
        #expect(HelperVersionCheck.compare(helperVersion: "6.0.0", appNumber: 6) == .same)
        #expect(HelperVersionCheck.compare(helperVersion: "5.0.0", appNumber: 6) == .helperOlder(helper: "5.0.0"))
        #expect(HelperVersionCheck.compare(helperVersion: "7.0.0", appNumber: 6) == .helperNewer(helper: "7.0.0"))
        #expect(HelperVersionCheck.compare(helperVersion: "dev", appNumber: 6) == .unknown(helper: "dev"))
        #expect(HelperVersionCheck.compare(helperVersion: HACVersion.semver) == .same)
        #expect(HelperVersionCheck.same.message() == nil)
        #expect(HelperVersionCheck.helperNewer(helper: "99.0.0").message(self: "hac") == "hac がヘルパー（hacd）より古いです（ヘルパー v99.0.0、hac v\(HACVersion.semver)）。新しいアプリに入れ替えてください。")
    }
}
