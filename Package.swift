// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "ClipVault",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ClipVault", targets: ["ClipVault"])
    ],
    dependencies: [
        .package(url: "https://github.com/georgecristea/MacUtilityKit.git", branch: "main")
    ],
    targets: [
        .executableTarget(
            name: "ClipVault",
            dependencies: [
                "MacUtilityKit",
                .product(name: "MUKUpdater", package: "MacUtilityKit")
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "ClipVaultTests",
            dependencies: ["ClipVault"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
