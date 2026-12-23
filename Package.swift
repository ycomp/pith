// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ConvertKit",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(name: "PithCore", targets: ["PithCore"]),
        .library(name: "PithEngine", targets: ["PithEngine"]),
        .library(name: "PithUI", targets: ["PithUI"]),
        .library(name: "PareUI", targets: ["PareUI"])
    ],
    targets: [
        .target(
            name: "PithCore",
            path: "Sources/PithCore"
        ),
        .target(
            name: "PithEngine",
            dependencies: ["PithCore"],
            path: "Sources/PithEngine"
        ),
        .target(
            name: "PithUI",
            dependencies: ["PithCore", "PithEngine"],
            path: "Sources/PithUI"
        ),
        .target(
            name: "AsciiRevealKit",
            path: "Sources/AsciiRevealKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PareUI",
            dependencies: [
                "PithCore",
                "PithEngine",
                "AsciiRevealKit"
            ],
            path: "Sources/PareUI"
        ),
        .testTarget(
            name: "PithCoreTests",
            dependencies: ["PithCore"],
            path: "Tests/PithCoreTests"
        ),
        .testTarget(
            name: "PithEngineTests",
            dependencies: ["PithEngine"],
            path: "Tests/PithEngineTests"
        ),
        .testTarget(
            name: "PithUITests",
            dependencies: ["PithUI"],
            path: "Tests/PithUITests"
        ),
        .testTarget(
            name: "PareUITests",
            dependencies: [
                "PareUI",
                "AsciiRevealKit"
            ],
            path: "Tests/PareUITests"
        )
    ]
)
