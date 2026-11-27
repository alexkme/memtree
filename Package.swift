// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "memtree",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "memtree", targets: ["memtree"])
    ],
    targets: [
        .target(name: "MemtreeCore"),
        .executableTarget(
            name: "memtree",
            dependencies: ["MemtreeCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "MemtreeTests",
            dependencies: ["MemtreeCore"]
        )
    ]
)
