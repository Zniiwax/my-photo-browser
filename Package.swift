// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoBrowser",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PhotoBrowser", targets: ["PhotoBrowser"]),
        .library(name: "PhotoBrowserCore", targets: ["PhotoBrowserCore"])
    ],
    targets: [
        .target(
            name: "PhotoBrowserCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "PhotoBrowser",
            dependencies: ["PhotoBrowserCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AVKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "PhotoBrowserCoreTests",
            dependencies: ["PhotoBrowserCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
