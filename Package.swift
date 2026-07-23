// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Closent",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Closent",
            path: "Sources/Closent",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
