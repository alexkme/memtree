// swift-tools-version: 6.2
import PackageDescription

// Support/Info.plist is the single source of the app version. Embedding it in the
// executable lets `memtree --version` read the same value when it runs outside
// Memtree.app. (SwiftPM does not track this file, so rebuild after editing it.)
let infoPlist = Context.packageDirectory + "/Support/Info.plist"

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
            resources: [.process("Resources")],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlist
                ])
            ]
        ),
        .testTarget(
            name: "MemtreeTests",
            dependencies: ["MemtreeCore"]
        )
    ]
)
