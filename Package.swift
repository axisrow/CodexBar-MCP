// swift-tools-version: 6.2.3
import PackageDescription

let package = Package(
    name: "CodexBar-MCP",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "codexbar-mcp", targets: ["CodexBarMCP"])],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0")],
    targets: [
        .executableTarget(name: "CodexBarMCP", dependencies: [.product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "CodexBarMCPTests", dependencies: ["CodexBarMCP"]),
    ]
)
