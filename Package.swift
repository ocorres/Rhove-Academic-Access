// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RhoveCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "RhoveCore", targets: ["RhoveCore"])],
    targets: [
        .target(name: "RhoveCore", path: "Rhove/Core"),
        .testTarget(name: "RhoveCoreTests", dependencies: ["RhoveCore"], path: "Tests/RhoveCoreTests")
    ]
)
