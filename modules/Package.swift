// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Focal",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "FocalCore", targets: ["FocalCore"]),
        .library(name: "FocalDesign", targets: ["FocalDesign"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "FocalCore",
            path: "core"
        ),
        .target(
            name: "FocalDesign",
            dependencies: ["FocalCore"],
            path: "design"
        ),
        .testTarget(
            name: "FocalCoreTests",
            dependencies: ["FocalCore", "FocalDesign"],
            path: "tests/core-tests"
        ),
        .testTarget(
            name: "FocalCodecTests",
            dependencies: ["FocalCore"],
            path: "tests/codec-tests"
        ),
        .testTarget(
            name: "FocalStoreTests",
            dependencies: ["FocalCore"],
            path: "tests/store-tests"
        ),
        .testTarget(
            name: "FocalSyncGitTests",
            dependencies: ["FocalCore"],
            path: "tests/sync-tests"
        ),
        .testTarget(
            name: "FocalViewsTests",
            dependencies: ["FocalCore"],
            path: "tests/views-tests"
        ),
        .testTarget(
            name: "FocalAITests",
            dependencies: ["FocalCore"],
            path: "tests/ai-tests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
