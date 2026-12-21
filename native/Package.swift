// swift-tools-version:6.0
//
// NetPilot — native networking core.
//
// HotspotCore is the reusable library: discovery, monitoring and the PF/dummynet
// traffic-shaping backend. Phase 1 drives it through the `hotspotctl` CLI; later
// phases link the same library into the app (unprivileged reads) and into the
// privileged launchd helper `hotspot-helper` (enforcement).

import PackageDescription

let package = Package(
    name: "HotspotNative",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "HotspotCore", targets: ["HotspotCore"]),
        .executable(name: "hotspotctl", targets: ["hotspotctl"]),
        .executable(name: "hotspot-helper", targets: ["hotspot-helper"]),
    ],
    targets: [
        .target(name: "HotspotCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "hotspotctl", dependencies: ["HotspotCore"]),
        // Privileged launchd daemon (Phase 5). Embedded in the app bundle by the
        // Runner "Embed privileged helper" build phase and registered via SMAppService.
        .executableTarget(name: "hotspot-helper", dependencies: ["HotspotCore"]),
        .testTarget(name: "HotspotCoreTests", dependencies: ["HotspotCore"]),
    ],
    swiftLanguageModes: [.v5]
)
