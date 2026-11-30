// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Blablabla",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "Blablabla",
            path: "Sources/Blablabla",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                // An app: everything runs on the main actor unless marked
                // `nonisolated` (the audio thread's converter, the logger).
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
            ]
        ),
    ]
)
