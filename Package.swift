// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DevClean",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "DevClean", path: "Sources/DevClean")
    ]
)
