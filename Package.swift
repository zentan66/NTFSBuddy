// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NTFSBuddy",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NTFSBuddyCore",
            targets: ["NTFSBuddyCore"]
        ),
        .executable(
            name: "NTFSBuddy",
            targets: ["NTFSBuddyApp"]
        )
    ],
    targets: [
        .target(
            name: "NTFSBuddyCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "NTFSBuddyApp",
            dependencies: ["NTFSBuddyCore"],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "NTFSBuddyCoreTests",
            dependencies: ["NTFSBuddyCore"]
        )
    ]
)
