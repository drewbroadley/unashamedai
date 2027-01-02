// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TummyGrumbles",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TummyGrumblesCore", targets: ["TummyGrumblesCore"]),
        .executable(name: "TummyGrumblesVerify", targets: ["TummyGrumblesVerify"])
    ],
    targets: [
        .target(name: "TummyGrumblesCore", path: "Sources/TummyGrumbles", resources: [.process("Resources")]),
        .executableTarget(name: "TummyGrumblesVerify", dependencies: ["TummyGrumblesCore"], path: "Sources/TummyGrumblesVerify")
    ]
)
