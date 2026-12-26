// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Edt",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "EdtKit",
            path: "Sources/EdtKit"
        ),
        .executableTarget(
            name: "Edt",
            dependencies: ["EdtKit"],
            path: "Sources/Edt"
        ),
        // Headless renderer used to eyeball the UI without a display session.
        .executableTarget(
            name: "EdtShot",
            dependencies: ["EdtKit"],
            path: "Sources/EdtShot"
        )
    ],
    swiftLanguageModes: [.v5]
)
