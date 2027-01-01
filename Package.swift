// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "stream",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "Stream", targets: ["Stream"]),
        .library(name: "Stream Test Support", targets: ["Stream Test Support"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/byte", branch: "main", traits: ["Ownership"]),
        .package(url: "https://github.com/rule-codes/cardinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/either", branch: "main"),
        .package(url: "https://github.com/rule-codes/iterator", branch: "main"),
        .package(url: "https://github.com/rule-codes/standard-library-extensions", branch: "main"),
    ],
    targets: [
        .target(
            name: "Stream",
            dependencies: [
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Either", package: "either"),
                .product(name: "Iterator", package: "iterator"),
            ],
            path: "Sources/Stream"
        ),
        .target(
            name: "Stream Test Support",
            dependencies: [
                .target(name: "Stream"),
                .product(name: "Byte Test Support", package: "byte"),
            ],
            path: "Tests/Support"
        ),
        .testTarget(
            name: "Stream Tests",
            dependencies: [
                .target(name: "Stream"),
                .target(name: "Stream Test Support"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Either", package: "either"),
                .product(name: "Iterator", package: "iterator"),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
            ],
            path: "Tests/Stream Tests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
