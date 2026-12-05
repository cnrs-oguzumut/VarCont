// swift-tools-version: 6.0
import PackageDescription
import Foundation

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasLocalWolfeHeaders = FileManager.default.fileExists(
    atPath: packageDir.appendingPathComponent("Sources/CAlglib/alglib/optimization.h").path
)

let package = Package(
    name: "VarCont",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "VarContCore",
            targets: ["VarContCore"]
        ),
        .executable(
            name: "VarContApp",
            targets: ["VarContApp"]
        )
    ],
    targets: [
        .target(
            name: "CAccelerateLAPACK",
            publicHeadersPath: "include",
            cSettings: [
                .define("ACCELERATE_NEW_LAPACK")
            ],
            linkerSettings: [
                .linkedFramework("Accelerate")
            ]
        ),
        .target(
            name: "CAlglib",
            publicHeadersPath: "include",
            cxxSettings: hasLocalWolfeHeaders
                ? [
                    .define("AE_OS", to: "AE_POSIX"),
                    .headerSearchPath("alglib"),
                    .unsafeFlags(["-w", "-fvisibility=hidden", "-fvisibility-inlines-hidden"])
                  ]
                : []
        ),
        .target(
            name: "VarContCore",
            dependencies: ["CAccelerateLAPACK", "CAlglib"],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "VarContApp",
            dependencies: ["VarContCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit")
            ]
        ),
        .testTarget(
            name: "VarContCoreTests",
            dependencies: ["VarContCore"]
        )
    ]
)
