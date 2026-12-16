// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Chirayomi",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ChirayomiCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Chirayomi", dependencies: ["ChirayomiCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ChirayomiCoreTests", dependencies: ["ChirayomiCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
