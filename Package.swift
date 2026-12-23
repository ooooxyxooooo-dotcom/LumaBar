// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LumaBar",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "DisplayCore", targets: ["DisplayCore"]),
        .executable(name: "LumaBar", targets: ["DisplayApp"])
    ],
    targets: [
        .target(
            name: "DisplayCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ColorSync"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "DisplayApp",
            dependencies: ["DisplayCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "DisplayCoreSelfTest",
            dependencies: ["DisplayCore"],
            path: "Tests/DisplayCoreSelfTest",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
