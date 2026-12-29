// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TwinHarbor",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "TwinHarbor", targets: ["TwinHarbor"])],
    targets: [
        .target(name: "HarborCore"),
        .executableTarget(name: "TwinHarbor", dependencies: ["HarborCore"]),
        .testTarget(name: "HarborCoreTests", dependencies: ["HarborCore"])
    ]
)
