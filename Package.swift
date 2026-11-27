// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TubiDesk",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "TubiDesk", resources: [.process("Resources")]),
        .testTarget(name: "TubiDeskTests", dependencies: ["TubiDesk"]),
    ]
)
