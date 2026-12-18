// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-spotlight-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "SpotlightMCPCore"),
        .executableTarget(
            name: "apple-spotlight-mcp",
            dependencies: ["SpotlightMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "SpotlightMCPCoreTests", dependencies: ["SpotlightMCPCore"]),
    ]
)
