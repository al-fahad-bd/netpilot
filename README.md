# NetPilot

Hotspot manager for macOS.

A macOS desktop app for controlling the internet bandwidth of each device connected to a Mac's Internet Sharing hotspot.

The app has two parts:
- **Flutter + GetX** UI (`lib/`).
- **Swift networking core** (`native/`), which handles discovery, monitoring and PF/dummynet traffic shaping.

## Status

| Phase | State |
|---|---|
| 1. Networking proof of concept (`native/`, `hotspotctl`) | Discovery verified. Shaping/blocking implemented but **awaiting root tests** ([docs/phase1-test-plan.md](docs/phase1-test-plan.md)). |
| 2. Flutter UI foundation | Done. |
| 3. Native integration | Done: real devices, status, interfaces and live hotspot throughput. See [docs/protocol.md](docs/protocol.md). |
| 5. Privileged helper | Built: SMAppService launchd daemon, pinned XPC, background re-apply, per-device counters. **Awaiting install tests H1–H11** ([docs/helper.md](docs/helper.md)). |
| 4. Bandwidth management from the app | Works through the helper once installed. Acceptance is gated on Phase 1 T2 and helper test H3. |
| 6. Analytics history | Built: the helper records 15-minute buckets in SQLite (also while the app is closed). Analytics, the dashboard "Data today" and Settings → Data use it. **Awaiting tests H12–H15** ([docs/helper.md](docs/helper.md#traffic-history-phase-6)). |
| 7. Packaging | Not started. |

> **The app shows real data by default.** Limits, blocks and per-device speeds need the
> background service: Settings → Background service → *Install*, then approve it in
> System Settings → General → Login Items & Extensions. Until then the app greys those
> controls out and says why.
>
> For UI work there is a mock backend: `--dart-define=BACKEND=mock`. In mock mode:
> - The sidebar shows a `MOCK DATA` badge.
> - Policies are labelled **Simulated**.
> - Nothing touches the network.

## Run the app

Requirements: macOS 15+, Xcode, Flutter 3.38+ (developed with 3.47).

```bash
flutter pub get
flutter run -d macos                 # debug, real network data
flutter run -d macos --dart-define=BACKEND=mock   # simulated data for UI work
flutter build macos --release        # build/macos/Build/Products/Release/NetPilot.app
```

Tests and lint:

```bash
flutter analyze
flutter test                         # unit + widget tests (all 6 screens at two window sizes)
flutter test integration_test -d macos   # real bridge, needs Internet Sharing ON + a client
(cd native && swift test)            # Swift core + helper contract
```

The Xcode build compiles `native/`'s `hotspot-helper` product and embeds it in the app
(`macos/scripts/embed_helper.sh`). Development builds are ad-hoc signed. If macOS refuses to
launch the helper from an ad-hoc build, select your team under Runner → Signing & Capabilities
(see "Open question H0" in [docs/helper.md](docs/helper.md)).

## Run the networking prototype (Phase 1)

```bash
cd native
swift build -c release && B=$PWD/.build/release/hotspotctl
$B clients                           # list hotspot devices, no sudo
sudo $B limit 192.168.2.77 --down 5M --up 2M
sudo $B monitor
sudo $B restore                      # removes everything it created
```

## Layout

```
lib/
  main.dart                  backend selection (--dart-define=BACKEND=mock), service init
  core/
    models/                  DeviceModel, NetworkStatusModel, traffic + schedule models
    services/                NetworkBackend + TrafficShaperService contracts, HotspotService, SettingsService
    theme/ widgets/ utils/   design system, shared widgets, formatters (bits/s, never MB/s)
    routes/
  data/
    native/                  NativeNetworkBackend (MethodChannel/EventChannel, protocol v3)
    mock/                    MOCK backend + seed data (UI development only)
    repositories/            AnalyticsRepository (history via the bridge; SQLite written by the helper)
  modules/<feature>/         bindings / controllers / views / widgets
    shell dashboard devices bandwidth analytics schedules settings
macos/Runner/NetworkBridge.swift  channel handlers; links the native/ package
macos/Runner/HelperClient.swift   SMAppService registration + pinned XPC client
macos/Runner/LaunchDaemons/       launchd plist for the helper
native/                      Swift package: HotspotCore, hotspotctl CLI, hotspot-helper daemon
docs/                        networking.md, phase1-test-plan.md, protocol.md, helper.md
```

## Policy states shown in the UI

| State | Meaning |
|---|---|
| **Verified** | The helper confirmed the kernel matches: PF rules, dummynet pipes and address table, with downloads not bypassing the shaper. Only the real backend can report this. |
| **Simulated** | Accepted by the mock backend. Nothing is enforced. |
| **Not verified** | A policy is stored but the kernel doesn't (fully) match it, or the helper isn't running. The tooltip lists the reasons. |
| **Applying…** | Waiting for the backend. |
| **Failed** | The backend rejected the policy or could not verify it. The error is in the tooltip. |
