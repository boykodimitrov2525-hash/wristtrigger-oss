// swift-tools-version: 6.0
import PackageDescription

// The camera library has no app, UI, executable or third-party dependencies.
let package = Package(
    name: "WristTrigger",
    platforms: [.macOS(.v14), .watchOS(.v10), .iOS(.v17)],
    products: [
        .library(name: "TriggerKit", targets: ["TriggerKit"]),
        .library(name: "TriggerUI", targets: ["TriggerUI"])
    ],
    targets: [
        .target(name: "TriggerKit", resources: [.copy("PrivacyInfo.xcprivacy")]),
        .target(name: "TriggerUI", dependencies: ["TriggerKit"], path: "App/TriggerUI"),
        .executableTarget(name: "TriggerSelfCheck", dependencies: ["TriggerKit"], path: "Tools/TriggerSelfCheck"),
        .executableTarget(name: "TriggerProbe", dependencies: ["TriggerKit"], path: "Tools/TriggerProbe"),
        .executableTarget(name: "TriggerUIRender", dependencies: ["TriggerKit", "TriggerUI"], path: "Tools/TriggerUIRender"),
        .testTarget(name: "TriggerKitTests", dependencies: ["TriggerKit"])
    ]
)
