// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    // An app: everything runs on the main actor unless marked `nonisolated`
    // (the audio thread's converter, the hotkey callback).
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Blablabla",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "Blablabla", path: "Sources/Blablabla", swiftSettings: settings),
        .testTarget(name: "BlablablaTests", dependencies: ["Blablabla"], path: "Tests/BlablablaTests",
                    swiftSettings: settings),
    ]
)
