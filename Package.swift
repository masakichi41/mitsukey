// swift-tools-version: 6.2
import PackageDescription

// scripts/build-engine.sh の出力
let engineLibrary = Context.packageDirectory + "/.build/engine/release"

// 最適化した debug ビルド（release より差分ビルドが速いため、テストに使う）
let fast: [SwiftSetting] = Context.environment["MITSUKEY_FAST"] != nil ? [.unsafeFlags(["-O"])] : []
// 変換エンジンに依存するターゲットを除く（Rust と CMake なしで、
// テストとアプリ側のコンパイルを確認できる）
let hasEngine = Context.environment["MITSUKEY_NO_ENGINE"] == nil

let mainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]
// InputMethodKit に並行処理の注釈がないため、Swift 5 モードにする
let inputMethod: [SwiftSetting] = mainActor + [.swiftLanguageMode(.v5)]

// 変換エンジン側のターゲット（MITSUKEY_NO_ENGINE を指定すると除く）
let engineTargets: [Target] = [
    // XPC サービスのプロセスで動作する
    .target(
        name: "MitsukeyEngine",
        dependencies: ["MitsukeyCore", "MitsukeyLink", "CMitsukeyNative", "ZenzBackend"],
        swiftSettings: fast,
        linkerSettings: [
            .unsafeFlags(["-L\(engineLibrary)", "-Xlinker", "-rpath", "-Xlinker", engineLibrary]),
            .linkedLibrary("mitsukey_engine"),
        ]
    ),
    .target(name: "CMitsukeyNative"),
    // azooKey が配布する llama.cpp のビルド（MIT）で、読みモデルの推論に使う
    .binaryTarget(
        name: "ZenzBackend",
        url:
            "https://github.com/azooKey/AzooKeyKanaKanjiConverter/releases/download/zenz-backend-v4/ZenzBackend.xcframework.zip",
        checksum: "cb0b60fa6dd2ea8f8284dee3ece874a518691fe4adcb18af94f488e891a1d26a"
    ),
    .executableTarget(
        name: "MitsukeyEngineService", dependencies: ["MitsukeyCore", "MitsukeyEngine", "MitsukeyLink"]),
]

let package = Package(
    name: "Mitsukey",
    platforms: [.macOS("27.0")],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2")],
    targets: [
        // 変換エンジンと AppKit に依存させない
        .target(name: "MitsukeyCore", swiftSettings: fast),
        // プロセス間の通信と共有データ
        .target(name: "MitsukeyLink", dependencies: ["MitsukeyCore"], swiftSettings: fast),
        .executableTarget(
            name: "Mitsukey", dependencies: ["MitsukeyCore", "MitsukeyLink"], swiftSettings: inputMethod),
        .executableTarget(
            name: "MitsukeySettings", dependencies: ["MitsukeyCore", "MitsukeyLink"], swiftSettings: mainActor),
        .executableTarget(name: "MitsukeySettingsOpener", swiftSettings: mainActor),
        // 通信機能を持つのはこのターゲットだけ
        .executableTarget(
            name: "MitsukeyUpdater", dependencies: ["MitsukeyLink", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: mainActor),
        // テストで共有する道具（release でもビルドされるため、@testable import は使わない）
        .target(name: "MitsukeyTestSupport", path: "Tests/MitsukeyTestSupport", swiftSettings: fast),
        .testTarget(
            name: "MitsukeyCoreTests", dependencies: ["MitsukeyCore", "MitsukeyTestSupport"], swiftSettings: fast),
        // 実際のファイルや UserDefaults を使うテストが多い
        .testTarget(
            name: "MitsukeyLinkTests", dependencies: ["MitsukeyCore", "MitsukeyLink", "MitsukeyTestSupport"],
            swiftSettings: fast),
    ] + (hasEngine ? engineTargets : [])
)
