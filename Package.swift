// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "scmd",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "scmd",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            // Sparkle's place in scmd.app, and next to the binary for `swift run`.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path",
            ])]
        ),
        .testTarget(name: "scmdTests", dependencies: ["scmd"]),
    ]
)
