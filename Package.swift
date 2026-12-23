// swift-tools-version: 6.0
import PackageDescription

// ターゲット構成（変更時は scripts/build-app.sh のバンドル組み立ても合わせて更新すること）
// - HACCore: 判定・pf ルール生成・パーサ・IPC。副作用なしの純粋ロジック中心。テスト対象。
// - hacd: root で動く LaunchDaemon。ネットワーク監視と pf 適用。
// - hac: CLI。
// - HostAccessControl: メニューバーアプリ。
let package = Package(
    name: "HostAccessControl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "hacd", targets: ["hacd"]),
        .executable(name: "hac", targets: ["hac"]),
        .executable(name: "HostAccessControl", targets: ["HostAccessControl"]),
    ],
    targets: [
        .target(name: "HACCore"),
        .executableTarget(
            name: "hacd",
            dependencies: ["HACCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("IOKit"),
            ]
        ),
        .executableTarget(name: "hac", dependencies: ["HACCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "HostAccessControl",
            dependencies: ["HACCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("CoreWLAN"),
                .linkedFramework("CoreLocation"),
            ]
        ),
        .testTarget(name: "HACCoreTests", dependencies: ["HACCore"]),
    ]
)
