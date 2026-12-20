// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Qlipper",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Qlipper"),
        .testTarget(name: "QlipperTests", dependencies: ["Qlipper"])
    ]
)
