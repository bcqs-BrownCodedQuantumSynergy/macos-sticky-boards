// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StickyBoards",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "StickyCore", targets: ["StickyCore"]),
        .executable(name: "OutputSticky", targets: ["OutputSticky"]),
        .executable(name: "StickyCoreChecks", targets: ["StickyCoreChecks"])
    ],
    targets: [
        .target(name: "StickyCore"),
        .executableTarget(name: "OutputSticky", dependencies: ["StickyCore"]),
        .executableTarget(name: "StickyCoreChecks", dependencies: ["StickyCore"], path: "Tests/StickyCoreTests")
    ],
    swiftLanguageVersions: [.v5]
)
