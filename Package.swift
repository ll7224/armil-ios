// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Armil",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "ArmilCore",
            targets: ["ArmilCore"]
        ),
    ],
    targets: [
        .target(
            name: "ArmilCore",
            path: "Armil/Core",
            exclude: [
                "DesignSystem",
            ],
            sources: [
                "Networking",
                "Security",
                "Domain",
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
        .testTarget(
            name: "ArmilTests",
            dependencies: ["ArmilCore"],
            path: "ArmilTests",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency"),
            ]
        ),
    ]
)
