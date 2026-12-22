// swift-tools-version:5.9
// Lets the plain-Swift core be tested anywhere with `swift test`.
import PackageDescription

let package = Package(
    name: "CamGlanceCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    targets: [
        .target(name: "CamGlanceCore", path: "Core"),
        .testTarget(name: "CamGlanceCoreTests", dependencies: ["CamGlanceCore"], path: "Tests/CamGlanceCoreTests")
    ]
)
