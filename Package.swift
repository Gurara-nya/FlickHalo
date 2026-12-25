// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FlickHalo",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "FlickHaloKit", targets: ["FlickHaloKit"]),
        .executable(name: "FlickHalo", targets: ["FlickHaloApp"]),
        .executable(name: "FlickHaloVerify", targets: ["FlickHaloVerify"])
    ],
    targets: [
        .target(name: "CRime"),
        .target(
            name: "FlickHaloKit",
            dependencies: ["CRime"],
            path: "Sources/FlickHaloKit",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Metal"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "FlickHaloApp",
            dependencies: ["FlickHaloKit"],
            path: "Sources/FlickHaloApp"
        ),
        .executableTarget(
            name: "FlickHaloVerify",
            dependencies: ["FlickHaloKit"],
            path: "Sources/FlickHaloVerify"
        )
    ]
)
