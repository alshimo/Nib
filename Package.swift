// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Nib",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Auto-updates. The framework is copied into Nib.app by scripts/build.sh.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
    ],
    targets: [
        .executableTarget(
            name: "Nib",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Nib",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                // Inside Nib.app the framework is in Contents/Frameworks; next to the binary during builds.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                              "-Xlinker", "-rpath", "-Xlinker", "@executable_path"]),
            ]
        ),
    ]
)
