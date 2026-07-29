// swift-tools-version: 6.2

import Foundation
import PackageDescription

// Swift Testing ships inside full Xcode, but a CommandLineTools-only machine
// must link the framework from the CLT copy explicitly. Only inject those
// paths when they exist so the package stays buildable on machines (and CI
// runners) that use a complete Xcode toolchain.
let commandLineToolsFrameworks =
    "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let commandLineToolsLibraries =
    "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
let usesCommandLineToolsTesting = FileManager.default.fileExists(
    atPath: commandLineToolsFrameworks
)

let testSwiftSettings: [SwiftSetting] = usesCommandLineToolsTesting
    ? [.unsafeFlags(["-F", commandLineToolsFrameworks])]
    : []
let testLinkerSettings: [LinkerSetting] = usesCommandLineToolsTesting
    ? [
        .unsafeFlags([
            "-F", commandLineToolsFrameworks,
            "-Xlinker", "-rpath",
            "-Xlinker", commandLineToolsFrameworks,
            "-Xlinker", "-rpath",
            "-Xlinker", commandLineToolsLibraries,
        ]),
        .linkedFramework("Testing"),
    ]
    : []

let package = Package(
    name: "RemotePhoneLink",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "RemotePhoneLink", targets: ["RemotePhoneLink"]),
    ],
    targets: [
        .executableTarget(
            name: "RemotePhoneLink",
            path: "Sources/RemotePhoneLink",
            exclude: ["Resources"],
            resources: [
                .process("Resources/zh-Hans.lproj"),
                .process("Resources/en.lproj"),
            ]
        ),
        .testTarget(
            name: "RemotePhoneLinkTests",
            dependencies: ["RemotePhoneLink"],
            path: "Tests/RemotePhoneLinkTests",
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        ),
    ]
)
