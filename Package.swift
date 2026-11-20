// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Tagger",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "TaggerApp", targets: ["TaggerApp"]),
        .executable(name: "tagger-cli", targets: ["tagger-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup", from: "2.14.4"),
    ],
    targets: [
        .target(
            name: "CTagLib",
            cxxSettings: [
                .unsafeFlags(["-std=c++17", "-I/opt/homebrew/include", "-I/opt/homebrew/include/taglib"]),
            ],
            linkerSettings: [
                .unsafeFlags(["-L/opt/homebrew/lib"]),
                .linkedLibrary("tag"),
                .linkedLibrary("z"),
            ]
        ),
        .target(name: "TaggerCore", dependencies: ["CTagLib", .product(name: "SwiftSoup", package: "SwiftSoup")]),
        .executableTarget(name: "TaggerApp", dependencies: ["TaggerCore"]),
        .executableTarget(name: "tagger-cli", dependencies: ["TaggerCore"]),
        .testTarget(
            name: "TaggerCoreTests",
            dependencies: ["TaggerCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: [
                // Command Line Tools ship the Swift Testing macro plugin outside the default search path.
                .unsafeFlags(["-plugin-path", "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"]),
            ]
        ),
    ]
)
