// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MarkodeCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MarkodeCore", targets: ["MarkodeCore"]),
    ],
    targets: [
        .target(name: "MarkodeCore"),
        .testTarget(name: "MarkodeCoreTests", dependencies: ["MarkodeCore"]),
    ]
)
