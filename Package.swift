// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Harbor",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "HarborCore"),
        .executableTarget(
            name: "Harbor",
            dependencies: ["HarborCore"],
            // AppKit delegate/data-source protocols are easier in Swift 5 mode; the core stays Swift 6.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "HarborCoreTests", dependencies: ["HarborCore"]),
    ]
)
