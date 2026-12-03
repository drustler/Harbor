// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Harbor",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Terminal emulator for the built-in terminal panel (F4). MIT licensed.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "HarborCore"),
        .executableTarget(
            name: "Harbor",
            dependencies: ["HarborCore", .product(name: "SwiftTerm", package: "SwiftTerm")],
            // AppKit delegate/data-source protocols are easier in Swift 5 mode; the core stays Swift 6.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "HarborCoreTests", dependencies: ["HarborCore"]),
    ]
)
