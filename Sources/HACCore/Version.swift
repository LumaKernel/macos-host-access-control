/// バージョンの正本はリポジトリ直下の VERSION（整数のみ）。ここは一致検査される写し（VersionTests）。
/// 変更をコミットするごとに VERSION とここを +1 する。Info.plist はビルド時に VERSION から書き込まれる。
public enum HACVersion {
    public static let number = 5
    public static var semver: String { "\(number).0.0" }
}
