// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CelestiaAddonValidator",
    platforms: [
        .macOS("12.0"), .iOS("15.0"), .watchOS("8.0"), .tvOS("15.0")
    ],
    dependencies: [
        .package(url: "https://github.com/levinli303/OpenCloudKit.git", from: "1.0.1"),
        .package(url: "https://github.com/levinli303/async-request.git", from: "1.1.2", traits: ["AsyncHTTPClient"]),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.2.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.7.1"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.0"),
    ],
    targets: [
        .systemLibrary(
            name: "CGdkPixbuf",
            pkgConfig: "gdk-pixbuf-2.0",
            providers: [.apt(["libgdk-pixbuf-2.0-dev"]), .brew(["gdk-pixbuf"])]
        ),
        .target(
            name: "CelestiaCatalogParser"
        ),
        .target(
            name: "CelestiaAddonValidator",
            dependencies: [
                .product(name: "OpenCloudKit", package: "OpenCloudKit"),
                .product(name: "AsyncRequest", package: "async-request"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .target(name: "CelestiaCatalogParser"),
                .target(name: "CGdkPixbuf"),
            ]
        ),
        .executableTarget(
            name: "CelestiaAddonValidatorApp",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "OpenCloudKit", package: "OpenCloudKit"),
                .target(name: "CelestiaAddonValidator")
            ]
        ),
        .executableTarget(
            name: "CelestiaCatalogParserApp",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .target(name: "CelestiaCatalogParser"),
            ]
        ),
        .executableTarget(
            name: "CelestiaWorkshopSyncApp",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "OpenCloudKit", package: "OpenCloudKit"),
                .product(name: "CloudKitCodable", package: "OpenCloudKit"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .target(name: "CelestiaAddonValidator"),
            ]
        ),
        .testTarget(
            name: "CelestiaAddonValidatorTests",
            dependencies: [
                .target(name: "CelestiaAddonValidator"),
                .target(name: "CelestiaWorkshopSyncApp"),
                .product(name: "OpenCloudKit", package: "OpenCloudKit"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ]
        ),
    ]
)
