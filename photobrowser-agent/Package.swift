// swift-tools-version: 6.0
import PackageDescription

// 独立包：只依赖 PhotoBrowserCore，不改动 PhotoBrowser 本身的 Package.swift。
// 这样 app 的构建完全不受影响，CLI 只是同一个排版引擎的另一个入口。
let package = Package(
    name: "photolayout-cli",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "..")
    ],
    targets: [
        .executableTarget(
            name: "photolayout",
            dependencies: [
                .product(name: "PhotoBrowserCore", package: "PhotoBrowser")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
