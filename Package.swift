// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Snag",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "Snag", targets: ["Snag"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "Snag",
            dependencies: ["SnagObjC"],
            path: "ios/Snag"
        ),
        .target(
            name: "SnagObjC",
            dependencies: [],
            path: "ios/SnagObjC",
            publicHeadersPath: "include"
        ),
        .testTarget(
            name: "SnagTests",
            dependencies: ["Snag"],
            path: "ios/Tests"
        )
    ]
)
