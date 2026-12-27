// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TriggerKitExample",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "WristTrigger", path: "../..")],
    targets: [
        .executableTarget(name: "Example", dependencies: [
            .product(name: "TriggerKit", package: "WristTrigger")
        ]),
        .executableTarget(name: "CameraDemo", dependencies: [
            .product(name: "TriggerKit", package: "WristTrigger")
        ])
    ]
)
