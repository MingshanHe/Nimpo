// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Nimpo",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "NimpoCore", targets: ["NimpoCore"]),
        .library(name: "NimpoKit", targets: ["NimpoKit"]),
        .executable(name: "NimpoMac", targets: ["NimpoMac"]),
        .executable(name: "NimpoChecks", targets: ["NimpoChecks"]),
    ],
    targets: [
        .target(name: "NimpoCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "NimpoKit", dependencies: ["NimpoCore"],
                resources: [.copy("Resources/Content")]),
        .executableTarget(name: "NimpoMac", dependencies: ["NimpoKit"]),
        .executableTarget(name: "NimpoChecks", dependencies: ["NimpoCore"]),
    ]
)
