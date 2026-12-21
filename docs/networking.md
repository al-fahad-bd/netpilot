# Networking: feasibility findings and design decisions

Status: **Phase 1 in progress.** Discovery has been verified on the target machine. Shaping and blocking are implemented but **not yet verified**, because they need root and a client device: see [phase1-test-plan.md](phase1-test-plan.md).

## 1. Target machine (observed 2026-12-10)

| Item | Observed |
|---|---|
| OS | macOS **26.6.2** (Tahoe), build 25G83, Darwin 25.6.0, arm64. The spec says macOS 15; the core is built for macOS 15+, but it has only been tested on 26. |
| PF | `/sbin/pfctl` present. Supports `dummynet` rules, `dummynet-anchor`, `-E`/`-X` enable tokens and `-s References`. |
| dummynet | `/usr/sbin/dnctl` present (`man dnctl` is installed). Pipe bandwidth is a 32-bit bit/s field. |
| ipfw / tc | Not present. Linux `tc` does not exist on macOS. |
| Forwarding | `net.inet.ip.forwarding=1`, `net.inet6.ip6.forwarding=1` while sharing is on. |
| Internet Sharing | `en0` (Ethernet) → **`bridge100`** 192.168.2.1/24, member **`ap1`** (the soft-AP on Wi-Fi `en1`). |
| IPv6 on the hotspot | `bridge100` has a ULA (`fd58:cef:d427:203d::/64`), and clients have several fd58 addresses each. |
| Bridge sysctls | `net.link.bridge.output_skip_filters=1`. **This is a risk for download shaping** (see §4). |

## 2. Discovery (verified, no root needed)

| Source | What it gives | Caveats |
|---|---|---|
| `/etc/bootpd.plist`, the subnet with `_creator = com.apple.NetworkSharing` | LAN interface, subnet, gateway, DHCP range | The file can outlive a stopped share, so we also require the interface to be up and to hold the gateway IP. |
| `/Library/Preferences/SystemConfiguration/com.apple.nat.plist` | Upstream device, the "share to" devices, the NAT enabled flag | Undocumented format. Used for display only. |
| `/var/db/dhcpd_leases` | MAC, IP, hostname, lease expiry for every client ever seen | Undocumented and world-readable. Keeps history, so we use only the newest unexpired lease per MAC. Missing → we fall back to ARP/NDP. |
| Routing sysctl `NET_RT_FLAGS`/`RTF_LLINFO` (AF_INET, AF_INET6) | Live ARP + NDP entries with MAC and interface, which gives the IPv4 and IPv6 addresses per MAC | Entries expire for idle clients. NDP entries all report `rmx_expire == 0`, so the "permanent" flag is not used for IPv6. Our own addresses are excluded by matching our MAC instead. |
| `NET_RT_IFLIST2` (`if_data64`) | 64-bit byte counters for each interface (hotspot totals without root) | The 32-bit counters from `getifaddrs` wrap at 4 GiB, so they are not used. |

**Identity.** The device ID is `mac:<mac>`. On this hotspot, **~95% of client MACs are locally administered, which means randomized "Private Wi-Fi Addresses"**. iOS and Android keep these stable per SSID by default, but "rotating" modes and resets change them, and the device then shows up as new. The UI must therefore let the admin re-assign an existing policy to a new MAC. A *Dev A* device can also appear under several historical MACs in the leases file.

## 3. Shaping and blocking backend: PF + dummynet

```
anchor  com.apple/990.MacHotspotManager      (child of the com.apple/* anchor points already in /etc/pf.conf)

table <hm_local>    const   { LAN v4 subnet, LAN v6 /64, 224/4, 255.255.255.255, fe80::/10, ff00::/8 }
table <hm_dev_N>    persist { every current IPv4 + IPv6 address of device N }

dummynet in  quick on bridge100 from <hm_dev_N> to ! <hm_local> pipe 40000+2N     # upload
dummynet out quick on bridge100 from ! <hm_local> to <hm_dev_N> pipe 40000+2N+1   # download
block drop in  quick on bridge100 from <hm_dev_N> to ! <hm_local>                 # only when blocked
block drop out quick on bridge100 from ! <hm_local> to <hm_dev_N>                 # only when blocked
```

Decisions and why:

1. **Child anchor of `com.apple/*`, never the main ruleset.** The stock `/etc/pf.conf` already evaluates `com.apple/*` for scrub, nat, rdr, **dummynet** and filter rules. Loading `pfctl -a com.apple/990.MacHotspotManager -f -` replaces only our ruleset, atomically. Reloading the main ruleset is what pf.conf warns against, because it detaches anchors that system services such as Internet Sharing insert at runtime.
2. **Classify on the LAN side of the NAT.** On `bridge100` the client's own addresses are still visible. On `en0` everything has already been translated to the Mac's IP.
   - Upload (client → internet) = `in on bridge100`.
   - Download (internet → client) = `out on bridge100`.
3. **Per-device tables instead of per-IP rules.** A policy belongs to a MAC. The table holds all of that MAC's current v4 and v6 addresses, so **IPv6 cannot bypass a limit**. An IP change only needs `pfctl -t … -T replace` (`hotspotctl refresh`), not a rule reload.
4. **Every managed device gets pipes, even when unlimited (`bw 0`).** The pipe counters (`dnctl pipe show`) then double as per-device traffic accounting. Monitoring is one `dnctl` call per sample, with no packet capture and no inspection of content.
5. **Traffic to the Mac itself is exempt.** DHCP, DNS and local services stay reachable, so a blocked device remains visible and identifiable.
6. **We own a fixed pipe range (40000–41999) and our own pf enable token.** `restore` empties our anchor, flushes our tables, deletes our pipes and releases our token with `pfctl -X`. It never runs `pfctl -F all` on the main ruleset and never runs `dnctl flush`, so Network Link Conditioner and other users are untouched.
7. **Desired, applied and verified state are kept apart.**
   - The desired state is `/Library/Application Support/MacHotspotManager/shaper-state.json` (root-owned, 0644).
   - `verify` reads back pf status, the anchor rules, the table contents and the pipe bandwidths.
   - A device reports `verified` only if every one of those matches.
8. **No shell.** Only `/sbin/pfctl` and `/usr/sbin/dnctl`, run with argv arrays. Every rule token comes from a validated type (`IPAddress` via `inet_pton`, an integer pipe number, an interface regex, a sanitised comment). There is no free-form string path from the UI to a command.

### Findings on the real machine (2026-12-21, macOS 26)

- **`dnctl pipe show` is incomplete.** It lists only some of the pipes that exist. Pipes 49990–49992 were configured; only 49991 was listed, and `dnctl pipe 49990 show` printed nothing. Yet `dnctl pipe delete 49990` succeeded once and failed the second time, so the pipe had existed. Verification therefore never treats an unlisted pipe as missing. It still fails a *listed* pipe whose rate is wrong. Per-device rates read from pipe counters are only available for listed pipes.
- **`bw 0` pipes are never listed.** "Unlimited" is configured as an explicit 2.1 Gbit/s ceiling (`PFDummynetShaper.unlimitedPipeBps`), so those pipes can be listed and counted when `dnctl` shows them.
- Before these two changes, every policy was reported "not verified", and the helper re-applied everything about every 70 s as "drift".

## 4. Open questions (Phase 1 must answer them on the real machine)

| # | Question | Why it is uncertain | How the test plan answers it |
|---|---|---|---|
| Q1 | Does `dummynet out on bridge100` see forwarded download traffic? | `net.link.bridge.output_skip_filters=1` suggests the bridge may skip pf on output. | The download pipe's byte counter stays at 0 under load = no. Fallbacks: hook on `ap1` (`hotspotctl hook --down ap1`), or the sysctl set to 0 (system-wide side effects; last resort). |
| Q2 | Is Internet Sharing's NAT implemented in pf, and does PF have to be enabled for sharing anyway? | It is not documented. | `probe`: `pfctl -s info`, `-s References`, `-v -s Anchors`. |
| Q3 | Does our child anchor survive sharing being toggled, Wi-Fi restarts, sleep and reboot? | System services reload pf. | `verify` after each event. Reboot is expected to wipe it, and the Phase 5 daemon re-applies at boot. |
| Q4 | Is the throughput of `bw 0` (monitor-only) pipes the same as with no rule? | dummynet still queues packets. | A/B speed test, unlimited vs `restore`. |
| Q5 | Does blocking kill flows that are already open? | It depends on whether pf keeps state on `bridge100`. | A long download must stop within ~2 s of `block`. |
| Q6 | Do clients have *internet* IPv6 through sharing? | Upstream `en0` has no global IPv6 today, so this cannot be observed here. | Re-test on an IPv6 uplink. The tables already include v6 addresses. |
| Q7 | Does `bridge100` keep its name? | It is named on creation. | `verify` after toggling. Nothing is hardcoded either way. |

If Q1 cannot be solved, the ranked fallbacks are:
1. Hook download on the member interface (`ap1`).
2. Use a NetworkExtension packet filter (`NEFilterPacketProvider` can drop/delay, but needs entitlement and approval, and is not designed for rate control).
3. Use an external OpenWrt or router backend behind the same `TrafficShaperService` interface.

The UI must show "download limiting unsupported", never a fake limit.

## 5. What runs as root, and when

Phase 1 runs root only through `sudo hotspotctl …`. Phase 5 moves the same `HotspotCore` code into a `SMAppService` launch daemon that exposes an allowlisted XPC API, with operations such as `applyDeviceLimit(mac, downBps, upBps)` and `block(mac)`. The daemon re-applies the desired state at boot and on network-change notifications. The Flutter app never runs as root.
