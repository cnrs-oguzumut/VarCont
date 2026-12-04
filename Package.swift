// swift-tools-version: 6.0
import PackageDescription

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
            name: "VarContCore",
            dependencies: ["CAccelerateLAPACK"],
            linkerSettings: [
                .linkedFramework("Accelerate")
            ]
        ),
        .executableTarget(
            name: "VarContApp",
            dependencies: ["VarContCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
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
