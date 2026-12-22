// swift-tools-version:5.9
import PackageDescription

// DevCleanCore tem TODAS as regras e não depende de interface: compila e é testado também no Linux.
// O app (SwiftUI) só existe no macOS.
var targets: [Target] = [
    .target(name: "DevCleanCore"),
    .executableTarget(name: "devclean-cli", dependencies: ["DevCleanCore"]),
    // Dentro de tests/: uma pasta Tests/ ao lado colidiria com ela no disco do macOS.
    .testTarget(name: "DevCleanCoreTests", dependencies: ["DevCleanCore"], path: "tests/DevCleanCoreTests"),
]
#if os(macOS)
targets.append(.executableTarget(name: "DevClean", dependencies: ["DevCleanCore"]))
#endif

let package = Package(name: "DevClean", platforms: [.macOS(.v13)], targets: targets)
