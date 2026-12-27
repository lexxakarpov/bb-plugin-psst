// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Psst",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure logic: no UI, no bb, no microphone. PsstCheck tests it without Xcode.
        .target(name: "PsstCore"),
        .executableTarget(name: "Psst", dependencies: ["PsstCore"]),
        .executableTarget(name: "PsstCheck", dependencies: ["PsstCore"]),
    ],
    swiftLanguageModes: [.v5]
)
