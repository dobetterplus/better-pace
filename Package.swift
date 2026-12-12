// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pace",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(name: "Pace", path: "Sources/Pace")
    ]
)
