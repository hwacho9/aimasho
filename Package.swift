// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Aimasho",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .executableTarget(
            name: "Aimasho",
            path: "Aimasho",
            exclude: ["Support", "AppIcon.xcassets"],
            resources: [.copy("Resources")]
        ),
        .testTarget(name: "AimashoTests", dependencies: ["Aimasho"], path: "AimashoTests")
    ]
)
