// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FakeID",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FakeIDCore"),
        .executableTarget(name: "FakeID", dependencies: ["FakeIDCore"]),
        .executableTarget(name: "fakeid-bench", dependencies: ["FakeIDCore"]),
        .testTarget(name: "FakeIDCoreTests", dependencies: ["FakeIDCore"]),
    ]
)
