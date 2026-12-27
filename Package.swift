// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "aerial-queue",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "aerial-queue", targets: ["AerialQueue"])],
    targets: [
        .executableTarget(name: "AerialQueue", path: "Sources"),
    ]
)
