// swift-tools-version: 6.0
import PackageDescription

// Builds only the Foundation-only logic so it can be tested on Linux. The app
// itself is built from project.yml by XcodeGen, which compiles the same files
// straight into each target; this package is never linked by Xcode.
let package = Package(
    name: "SeddlyCore",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "SeddlyCore", targets: ["SeddlyCore"]),
    ],
    targets: [
        .target(name: "SeddlyCore", path: "Seddly/Sources/Shared/Core"),
        .testTarget(name: "SeddlyCoreTests", dependencies: ["SeddlyCore"], path: "SeddlyTests/CoreTests"),
    ]
)
