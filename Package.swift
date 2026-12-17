// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoBrowser",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PhotoBrowser", targets: ["PhotoBrowser"]),
        .executable(name: "photobrowser-mcp", targets: ["PhotoBrowserMCP"]),
        .library(name: "PhotoBrowserCore", targets: ["PhotoBrowserCore"])
    ],
    targets: [
        .target(
            name: "PhotoBrowserCore",
            // 相框文字用的 Outfit（OFL 许可，随包分发并附许可原文）。
            // 用逐字重的静态字面，而不是可变字体：可变字体的默认实例是 Thin，
            // 一旦字重轴没吃到就会静默变成极细的字，出问题看不出来。
            resources: [
                .copy("Resources/Outfit-Light.ttf"),
                .copy("Resources/Outfit-Regular.ttf"),
                .copy("Resources/Outfit-Medium.ttf"),
                .copy("Resources/Outfit-SemiBold.ttf"),
                .copy("Resources/Outfit-Bold.ttf"),
                .copy("Resources/Outfit-OFL.txt"),
                .copy("Resources/Logos")
            ],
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
        .executableTarget(
            name: "PhotoBrowserMCP",
            dependencies: ["PhotoBrowserCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "PhotoBrowserCoreTests",
            dependencies: ["PhotoBrowserCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
