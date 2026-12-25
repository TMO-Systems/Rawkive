// swift-tools-version: 6.0
import PackageDescription

let settings: [SwiftSetting] = [.enableUpcomingFeature("BareSlashRegexLiterals")]

let package = Package(
    name: "Rawkive",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.1"),
    ],
    targets: [
        .target(name: "RawkiveCore", swiftSettings: settings),
        .executableTarget(
            name: "Rawkive",
            dependencies: ["RawkiveCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: settings,
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "RawkiveCoreTests", dependencies: ["RawkiveCore"], swiftSettings: settings),
    ],
    swiftLanguageModes: [.v5]
)
