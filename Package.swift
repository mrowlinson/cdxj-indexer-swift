// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "cdxj-indexer-swift",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "CDXJIndexerLib", targets: ["CDXJIndexerLib"]),
        .executable(name: "cdxj-indexer", targets: ["cdxj-indexer"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "CDXJIndexerLib",
            linkerSettings: [
                .linkedLibrary("z"),
            ]
        ),
        .executableTarget(
            name: "cdxj-indexer",
            dependencies: [
                "CDXJIndexerLib",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "CDXJIndexerTests",
            dependencies: ["CDXJIndexerLib"],
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
