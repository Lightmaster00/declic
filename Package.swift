// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Phos",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Phos",
            path: "Sources/Phos",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
            ]
        ),
        .testTarget(
            name: "PhosTests",
            dependencies: ["Phos"],
            path: "Tests/PhosTests"
        ),
    ]
)
