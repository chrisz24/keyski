// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Keyski",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Keyski", targets: ["Keyski"]),
        .library(name: "KeyskiKit", targets: ["KeyskiKit"]),
    ],
    targets: [
        .executableTarget(
            name: "Keyski",
            dependencies: ["KeyskiKit"],
            path: "Sources/Keyski"
        ),
        // Rules model, matching/priority, the remap state machine and persistence. No AppKit, fully testable.
        .target(
            name: "KeyskiKit",
            path: "Sources/KeyskiKit"
        ),
        .testTarget(
            name: "KeyskiKitTests",
            dependencies: ["KeyskiKit"],
            path: "Tests/KeyskiKitTests",
            exclude: ["Fixtures"]
        ),
    ]
)
