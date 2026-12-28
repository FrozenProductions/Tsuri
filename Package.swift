// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tsuri",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Tsuri")
    ]
)
