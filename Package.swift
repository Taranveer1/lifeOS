// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LifeOS",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "LifeOS", targets: ["LifeOS"])],
    targets: [
        .executableTarget(name: "LifeOS"),
        .testTarget(name: "LifeOSTests", dependencies: ["LifeOS"])
    ],
    swiftLanguageModes: [.v5]
)
