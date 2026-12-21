<p align="center">
  <img src="docs/images/hero.png" alt="NetPilot: see and control every device on your Mac's hotspot" width="100%">
</p>

<p align="center">
  <b>Per-device speed limits, blocking and live traffic for macOS Internet Sharing.</b><br>
  A native-feeling Mac app. No router, no extra hardware, no cloud account.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.38%2B-02569B?logo=flutter&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Status" src="https://img.shields.io/badge/status-early%20access-0A84FF">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-34C759"></a>
</p>

---

## Why NetPilot

Your Mac can share its internet connection over Wi-Fi in two clicks. What macOS doesn't give you is any **control** over it. One phone downloading updates can slow everyone else down, and there's no way to see who is using what.

NetPilot adds the missing control panel:

- **See every device** that joins your hotspot, live, with its name, address and current speed.
- **Set a speed limit per device**, separately for download and upload.
- **Block a device** with one click, and unblock it just as fast.
- **Cap the whole hotspot** with a shared budget that is split fairly by demand.
- **Schedule rules**, such as "limit the kids' tablet after 9 PM" or "block on weekends".
- **Track usage over time**: daily totals and which device used the most data.

Limits keep working when the app is closed and after a restart.

**Good for:** sharing a Mac's connection in an office or co-working space, a classroom or workshop, a family at home, a hotel or event, or anyone on a metered connection.

## Screenshots

<p align="center">
  <img src="docs/images/devices.png" alt="Devices: live speed and per-device limits" width="100%">
  <br><sub><b>Devices</b>: every client with live speed, today's usage, and download/upload limits.</sub>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/images/bandwidth.png" alt="Bandwidth control"><br><sub><b>Bandwidth control</b>: one budget for the whole hotspot, and every active policy at a glance.</sub></td>
    <td width="50%"><img src="docs/images/analytics.png" alt="Traffic analytics"><br><sub><b>Analytics</b>: daily data use and the devices that used the most.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/schedules.png" alt="Schedules"><br><sub><b>Schedules</b>: time-based limits and blocks that run on their own.</sub></td>
    <td width="50%"><img src="docs/images/dashboard-light.png" alt="Dashboard in light mode"><br><sub><b>Dashboard</b>: live speed and data use at a glance. Light and dark follow your Mac's appearance.</sub></td>
  </tr>
</table>

<sub>Screenshots use demo data.</sub>

## How it works

```
 Phone ─┐                         ┌──────────── your Mac ────────────┐
 Laptop ├── Wi-Fi hotspot ───────▶│  macOS Internet Sharing          │──▶ Internet
 Tablet ┘                         │        ▲                         │
                                  │        │ per-device rules         │
                                  │  NetPilot background service     │
                                  │        ▲                         │
                                  │        │ your settings            │
                                  │  NetPilot app                    │
                                  └──────────────────────────────────┘
```

1. **NetPilot finds your devices** by reading the Mac's own hotspot and network tables. Nothing is installed on the phones or laptops.
2. **You choose limits** in the app.
3. **A small background service applies them** using the firewall and traffic shaper built into macOS (PF and dummynet). It runs when the app is closed and after a restart.
4. **NetPilot checks its work.** Each device shows **Active** only once the system confirms that the rules are in place.

### Safe by design

- **The app itself never runs as administrator.** Only the background service has those rights, and macOS asks you to approve it once in System Settings.
- **Only NetPilot's own rules are touched.** They live in their own firewall section. macOS's rules and other apps' rules are left alone.
- **One click undoes everything.** Settings → *Restore defaults* removes every rule NetPilot created.
- **Your data stays on your Mac.** There's no account, no telemetry and no cloud. Usage history is stored locally, and you choose how long to keep it.

## Get started

> **Early access.** There is no signed download yet. Build it from source as shown below; it takes about five minutes with Flutter and Xcode installed.

**Requirements:** a Mac with macOS 15 or later, Xcode, and Flutter 3.38+.

```bash
git clone https://github.com/al-fahad-bd/netpilot.git
cd netpilot
flutter pub get
flutter build macos --release
open build/macos/Build/Products/Release/NetPilot.app
```

Then:

1. Turn on **Internet Sharing**: System Settings → General → Sharing.
2. In NetPilot, open **Settings → Background service → Install**.
3. Approve **NetPilot** in System Settings → General → **Login Items & Extensions**.
4. Open **Devices** and set your first limit.

Code signing: the background service needs the app to be signed with your Apple developer team. Copy `macos/Runner/Configs/Signing.xcconfig.example` to `Signing.xcconfig` and set your team ID, or pick your team in Xcode under Runner → Signing & Capabilities.

## FAQ

**Does it work with my iPhone's Personal Hotspot?**<br>
No. NetPilot manages the hotspot that your **Mac** creates through Internet Sharing.

**Are speeds in megabits or megabytes?**<br>
Megabits per second (Mbps), like your internet plan. 8 Mbps is about 1 MB/s of download.

**Will it slow down my own Mac?**<br>
No. Only traffic from devices on the hotspot passes through NetPilot's rules. The Mac's own traffic is untouched.

**A device shows up twice.**<br>
Phones often use a private, rotating Wi-Fi address (marked **Private** in the app). When the address changes, the device looks new. Rename it and apply its limit again.

**How do I remove NetPilot completely?**<br>
Settings → Background service → **Uninstall**. This removes the rules first, then the service. Then delete the app.

## For developers

NetPilot is a **Flutter** (GetX) desktop UI on top of a **Swift** networking core:

| Part | Where | What it does |
|---|---|---|
| App UI | `lib/` | Screens, state and design system. |
| Native bridge | `macos/Runner/` | Platform channels, service registration (SMAppService) and a secure XPC client. |
| Networking core | `native/` | Swift package: device discovery, PF + dummynet shaping, verification, schedules, budget, history. |
| Background service | `native/Sources/hotspot-helper` | launchd daemon that applies and maintains policies. |
| CLI | `native/Sources/hotspotctl` | The same engine from Terminal, for testing and debugging. |

```bash
flutter run -d macos --dart-define=BACKEND=mock   # demo data, touches nothing on the network
flutter test && (cd native && swift test)         # Flutter and Swift tests
```

Architecture, test plans and protocol details: [docs/development.md](docs/development.md), [docs/networking.md](docs/networking.md), [docs/helper.md](docs/helper.md), [docs/protocol.md](docs/protocol.md).

## Roadmap

- [x] Live devices, speeds and usage history
- [x] Per-device limits, blocking, global budget and schedules
- [x] Background service with self-checks and automatic repair
- [ ] Signed and notarized download (DMG)
- [ ] Menu bar mode
- [ ] Data caps per device ("stop after 2 GB a day")

## License

NetPilot is open source under the [MIT License](LICENSE). You can use, modify and distribute it, including commercially, as long as you keep the copyright notice.
