// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Meter",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(name: "Meter", resources: [.copy("Art")]),
        .testTarget(name: "MeterTests", dependencies: ["Meter"])
    ]
)
