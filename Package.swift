// swift-tools-version: 6.0
import PackageDescription

// Absolute path to the Info.plist that is linked into the executable's
// __TEXT,__info_plist section. macOS reads TCC usage descriptions and the
// bundle identifier from there for plain command-line binaries.
let infoPlistPath = "\(Context.packageDirectory)/Resources/Info.plist"

let package = Package(
    name: "apple-tools",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "apple-tools", targets: ["AppleToolsCLI"]),
        .library(name: "AppleToolsKit", targets: ["AppleToolsKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
    ],
    targets: [
        .target(
            name: "AppleToolsKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "AppleToolsCLI",
            dependencies: [
                "AppleToolsKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ])
            ]
        ),
        .testTarget(
            name: "AppleToolsKitTests",
            dependencies: ["AppleToolsKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
