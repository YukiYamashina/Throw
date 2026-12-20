// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Throw",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Throw",
            path: "Sources/Throw",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Network"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
