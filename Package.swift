// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Ordinary ad-hoc builds only check GitHub. Signed builds can embed Sparkle.
let includesSparkle = ProcessInfo.processInfo.environment["TUBI_DESK_UPDATE_PUBLIC_KEY"]?.isEmpty == false

let package = Package(
    name: "TubiDesk",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "TubiDesk",
            dependencies: includesSparkle ? ["Sparkle"] : [],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "TubiDeskTests", dependencies: ["TubiDesk"]),
    ] + (includesSparkle ? [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
        ),
    ] : [])
)
