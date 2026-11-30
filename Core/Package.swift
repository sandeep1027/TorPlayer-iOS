// swift-tools-version:5.9
import PackageDescription

// The parts of TorPlayer without any screens, ported from the Android app's
// ":core" module. Builds and tests on Linux as well as for iPhone.
let package = Package(
    name: "TorPlayerCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "TorPlayerCore", targets: ["TorPlayerCore"]),
    ],
    targets: [
        .target(name: "TorPlayerCore"),
        .testTarget(name: "TorPlayerCoreTests", dependencies: ["TorPlayerCore"]),
    ]
)
