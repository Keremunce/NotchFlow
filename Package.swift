// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NotchFlow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NotchFlowCore", targets: ["NotchFlowCore"]),
        .executable(name: "NotchFlow", targets: ["NotchFlow"])
    ],
    targets: [
        .target(
            name: "NotchFlowCore",
            dependencies: []
        ),
        .executableTarget(
            name: "NotchFlow",
            dependencies: ["NotchFlowCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "NotchFlowTests",
            dependencies: ["NotchFlowCore"],
            path: "Tests/NotchFlowTests"
        )
    ]
)
