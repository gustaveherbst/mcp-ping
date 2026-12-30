// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MCPPing",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MCPPingCore", targets: ["MCPPingCore"]),
        .executable(name: "MCPPing", targets: ["MCPPing"])
    ],
    targets: [
        .target(
            name: "MCPPingCore",
            path: "Sources/MCPPing"
        ),
        .executableTarget(
            name: "MCPPing",
            dependencies: ["MCPPingCore"],
            path: "Sources/MCPPingEntry"
        ),
        .testTarget(
            name: "MCPPingTests",
            dependencies: ["MCPPingCore"],
            path: "Tests/MCPPingTests"
        )
    ]
)
