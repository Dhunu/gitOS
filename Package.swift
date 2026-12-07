// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GitOS",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "GitOS", dependencies: ["Sparkle"], path: "Sources/GitOS",
            // VideoPlayer subclasses AVKit's AVPlayerView, but the linker drops the auto-linked AVKit
            // because no GitOS code names an AVKit symbol, so opening a video preview aborted.
            linkerSettings: [.linkedFramework("AVKit")]
        ),
        .testTarget(name: "GitOSTests", dependencies: ["GitOS"], path: "Tests/GitOSTests"),
    ]
)
