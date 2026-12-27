// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Drowse",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "drowse", targets: ["drowse"]),
        .executable(name: "DrowseApp", targets: ["DrowseApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", .upToNextMajor(from: "1.0.0"))
    ],
    targets: [
        .target(name: "DrowseCore", dependencies: [.product(name: "MCP", package: "swift-sdk")]),
        .executableTarget(name: "drowse", dependencies: ["DrowseCore"]),
        .executableTarget(name: "DrowseApp", dependencies: ["DrowseCore"]),
        .executableTarget(name: "FakeServer", path: "Tests/FakeServer"),
        .executableTarget(name: "FakeClaude", path: "Tests/FakeClaude"),
        .testTarget(
            name: "DrowseCoreTests",
            dependencies: ["DrowseCore", "FakeServer", "FakeClaude", .product(name: "MCP", package: "swift-sdk")]),
    ],
    swiftLanguageModes: [.v6]
)
