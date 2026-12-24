// swift-tools-version:5.9
import Foundation
import PackageDescription

// STORE_BUILD=1 (set by the Mac App Store build, kit/store/store.sh) leaves out the folder-based
// updater, which the store doesn't allow, and its tests. Direct builds are unchanged.
let store = ProcessInfo.processInfo.environment["STORE_BUILD"] == "1"
let updates = store ? ["Updates"] : []
let storeDefines: [SwiftSetting] = store ? [.define("STORE_BUILD")] : []

let package = Package(
    name: "GifMaker",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "GifMaker", targets: ["GifMaker"]),
        .library(name: "GifMakerCore", targets: ["GifMakerCore"]),
        .executable(name: "gifmaker-mcp", targets: ["GifMakerMCP"]),
    ],
    targets: [
        // Everything that doesn't need a window: recording, GIF/MP4 encoding, models.
        .target(name: "GifMakerCore", exclude: updates, swiftSettings: storeDefines),
        // The AppKit/SwiftUI app.
        .executableTarget(name: "GifMaker", dependencies: ["GifMakerCore"], exclude: updates, swiftSettings: storeDefines),
        // An MCP server so AI agents can record the screen and make GIFs.
        .executableTarget(name: "GifMakerMCP", dependencies: ["GifMakerCore"], swiftSettings: storeDefines),
        .testTarget(name: "GifMakerCoreTests", dependencies: ["GifMakerCore"],
                    exclude: store ? ["UpdateTests.swift"] : []),
    ]
)
