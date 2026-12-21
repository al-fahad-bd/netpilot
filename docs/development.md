# Development

NetPilot has two parts:
- A **Flutter + GetX** UI (`lib/`).
- A **Swift networking core** (`native/`). It handles discovery, monitoring and PF/dummynet traffic shaping, and builds the privileged `hotspot-helper` daemon and the `hotspotctl` CLI.

## Status

| Area | State |
|---|---|
| Discovery, live status and throughput | Done. Verified on a real Mac. |
| Per-device limits and blocking | Done. Applied by the helper and verified against the kernel on macOS 26 (2026-12-21). See [networking.md](networking.md#findings-on-the-real-machine-2026-12-21-macos-26). |
| Privileged helper | Done: SMAppService launchd daemon, pinned XPC, background re-apply, per-device counters. Remaining install tests: [helper.md](helper.md). |
| Global budget and schedules | Done. Run inside the helper. |
| Analytics history | Done. The helper records 15-minute buckets in SQLite, also while the app is closed. |
| Packaging (signed, notarized DMG) | Not started. |

## Run and test

Requirements: macOS 15+, Xcode, Flutter 3.38+.

```bash
flutter pub get
flutter run -d macos                               # real network data
flutter run -d macos --dart-define=BACKEND=mock    # simulated data, touches nothing
flutter build macos --release                      # build/macos/Build/Products/Release/NetPilot.app

flutter analyze
flutter test                                       # unit + widget tests (every screen at two window sizes)
flutter test integration_test -d macos             # real bridge; needs Internet Sharing on and a client
(cd native && swift test)                          # Swift core + helper contract
```

The Xcode build compiles `native/`'s `hotspot-helper` product and embeds it in the app (`macos/scripts/embed_helper.sh`). The helper only launches from a team-signed build. Copy `macos/Runner/Configs/Signing.xcconfig.example` to `Signing.xcconfig` (git-ignored) and set your team. For a fast rebuild-and-restart loop, use `macos/scripts/dev_reinstall.sh`.

In mock mode, the sidebar shows a `MOCK DATA` badge, policies are labelled **Simulated**, and nothing touches the network.

## Release DMG

```bash
macos/scripts/make_release_dmg.sh                               # build/release/NetPilot-<version>.dmg + .sha256
NOTARY_PROFILE=netpilot-notary macos/scripts/make_release_dmg.sh  # also notarize and staple
```

The script uses a **Developer ID Application** certificate for the team in `Signing.xcconfig` when one is in the keychain. It re-signs with the hardened runtime and, if `NOTARY_PROFILE` is set, notarizes and staples the DMG. Without a Developer ID certificate, it keeps the development signature, and other Macs open the app only after System Settings → Privacy & Security → **Open Anyway**. Setup steps are in the script header.

## Command-line tool

```bash
cd native
swift build -c release && B=$PWD/.build/release/hotspotctl
$B clients                                  # list hotspot devices, no sudo
sudo $B limit 192.168.2.77 --down 5M --up 2M
sudo $B verify                              # per-device kernel check
sudo $B restore                             # removes everything it created
```

## Screenshots for the README

```bash
flutter test tool/screenshots/readme_shots_test.dart --update-goldens   # demo data, Retina
python3 tool/screenshots/compose_readme_images.py                       # frames them into docs/images/
flutter test tool/screenshots/screens_test.dart --update-goldens        # every screen, mock data (design review)
```

Both test files need `FLUTTER_ROOT` set (`export FLUTTER_ROOT=$(dirname $(dirname $(readlink -f $(which flutter))))`) so they can load the icon font.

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
    mock/                    mock backend + seed data (UI development only)
    repositories/            AnalyticsRepository (history via the bridge; SQLite written by the helper)
  modules/<feature>/         bindings / controllers / views / widgets
    shell dashboard devices bandwidth analytics schedules settings
macos/Runner/NetworkBridge.swift  channel handlers; links the native/ package
macos/Runner/HelperClient.swift   SMAppService registration + pinned XPC client
macos/Runner/LaunchDaemons/       launchd plist for the helper
native/                      Swift package: HotspotCore, hotspotctl CLI, hotspot-helper daemon
tool/screenshots/            screenshot harnesses and README image composer
docs/                        networking.md, phase1-test-plan.md, protocol.md, helper.md
```

## Policy states shown in the UI

| State | Meaning |
|---|---|
| **Active** | The helper confirmed that the kernel matches the policy: PF rules, address table, and pipe rates for every pipe `dnctl` lists. |
| **Unconfirmed** | A policy is stored, but the kernel doesn't fully match it, the device is offline, or the helper isn't running. The tooltip lists the reasons. |
| **Applying…** | Waiting for the background service. |
| **Failed** | The background service rejected the policy. The error is in the tooltip. |
| **Simulated** | Accepted by the mock backend. Nothing is enforced. |
