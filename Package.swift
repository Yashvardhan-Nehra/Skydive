// swift-tools-version: 6.2
import PackageDescription

let parts = ["Commands", "Safety", "MacControl", "ClaudeConnection", "LocalModels", "Voice", "Engine", "PretendMac"]
let onMainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "VoicePilot",
    platforms: [.macOS(.v26)],
    targets: [.target(name: "Core"), .testTarget(name: "CoreTests", dependencies: ["Core"])]
        // Parts know only Core, never each other.
        + parts.flatMap { part -> [Target] in
            [.target(name: part, dependencies: ["Core"]),
             .testTarget(name: part + "Tests", dependencies: ["Core", .target(name: part)])]
        }
        + [
            .target(name: "MenuBar", dependencies: ["Core"], swiftSettings: onMainActor),
            .testTarget(name: "MenuBarTests", dependencies: ["Core", "MenuBar"]),
            .executableTarget(name: "VoicePilot",
                              dependencies: ["Core", "MenuBar"] + parts.filter { $0 != "PretendMac" }.map { .target(name: $0) },
                              swiftSettings: onMainActor),
            .executableTarget(name: "vp", dependencies: ["Core"] + parts.map { .target(name: $0) }),
        ])
