// swift-tools-version: 6.0
import PackageDescription
import Foundation

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasLocalWolfeHeaders = FileManager.default.fileExists(
    atPath: packageDir.appendingPathComponent("Sources/CAlglib/alglib/optimization.h").path
)
let useSparkle = ProcessInfo.processInfo.environment["VARCONT_USE_SPARKLE"] == "1"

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
    dependencies: useSparkle
        ? [
            .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4")
          ]
        : [],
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
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Metal")
            ]
        ),
        .executableTarget(
            name: "VarContApp",
            dependencies: useSparkle
                ? [
                    "VarContCore",
                    .product(name: "Sparkle", package: "Sparkle")
                  ]
                : ["VarContCore"],
            swiftSettings: useSparkle
                ? [.define("VARCONT_USE_SPARKLE")]
                : [],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit")
            ] + (useSparkle
                ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
                : [])
        ),
        .testTarget(
            name: "VarContCoreTests",
            dependencies: ["VarContCore"]
        )
    ]
)
