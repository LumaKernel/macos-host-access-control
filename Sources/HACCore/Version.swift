/// バージョンの正本はリポジトリ直下の VERSION（整数のみ）。ここは一致検査される写し（VersionTests）。
/// 変更をコミットするごとに VERSION とここを +1 する。Info.plist はビルド時に VERSION から書き込まれる。
public enum HACVersion {
    public static let number = 8
    public static var semver: String { "\(number).0.0" }
}

/// アプリ（または CLI）と、動いているデーモンのバージョンの食い違い。
/// デーモンはアプリと別にインストールされるので、アプリだけ更新するとデーモンが古いまま残る。
public enum HelperVersionCheck: Equatable, Sendable {
    case same
    /// デーモンが古い。ヘルパーを入れ直せば直る。
    case helperOlder(helper: String)
    /// デーモンのほうが新しい。アプリ（CLI）を新しくする必要がある。
    case helperNewer(helper: String)
    /// デーモンのバージョン表記を解釈できない。
    case unknown(helper: String)

    /// helperVersion は Status.version（"6.0.0" の形）。
    public static func compare(helperVersion: String, appNumber: Int = HACVersion.number) -> HelperVersionCheck {
        guard let major = helperVersion.split(separator: ".").first.flatMap({ Int($0) }) else { return .unknown(helper: helperVersion) }
        if major == appNumber { return .same }
        return major < appNumber ? .helperOlder(helper: helperVersion) : .helperNewer(helper: helperVersion)
    }

    /// 利用者向けの説明。食い違いがなければ nil。self は「アプリ」か「hac」など、比べた側の呼び名。
    public func message(self name: String = "アプリ") -> String? {
        switch self {
        case .same:
            return nil
        case .helperOlder(let helper):
            return "ヘルパー（hacd）が古いままです（ヘルパー v\(helper)、\(name) v\(HACVersion.semver)）。ヘルパーを入れ直してください。"
        case .helperNewer(let helper):
            return "\(name) がヘルパー（hacd）より古いです（ヘルパー v\(helper)、\(name) v\(HACVersion.semver)）。新しいアプリに入れ替えてください。"
        case .unknown(let helper):
            return "ヘルパー（hacd）のバージョンを解釈できません: \(helper)"
        }
    }
}
