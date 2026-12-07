// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarkodeCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MarkodeCore", targets: ["MarkodeCore"]),
    ],
    dependencies: [
        .package(path: "../AppUpdateKit"),
    ],
    targets: [
        .target(name: "MarkodeCore"),
        .testTarget(
            name: "MarkodeCoreTests",
            dependencies: [
                "MarkodeCore",
                .product(name: "AppUpdateKit", package: "AppUpdateKit"),
            ]
        ),
    ]
)
