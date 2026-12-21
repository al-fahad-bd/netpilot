# Privileged helper (Phase 5)

`hotspot-helper` is the only component that runs as root. It is a launchd daemon embedded in the app bundle, and it applies, verifies and maintains the PF and dummynet policies.

```
NetPilot.app/Contents/
  MacOS/NetPilot                            Flutter app (user)
  MacOS/hotspot-helper                      daemon (root, launched by launchd)
  Library/LaunchDaemons/com.machotspotmanager.helper.plist
```

| Piece | Where |
|---|---|
| Helper source | `native/Sources/hotspot-helper/` (SwiftPM, links `HotspotCore`) |
| Shared contract | `native/Sources/HotspotCore/HelperProtocol.swift` |
| Code-signing pinning | `native/Sources/HotspotCore/CodeSigning.swift` |
| Shared enforcement path | `native/Sources/HotspotCore/PolicyEngine.swift` (also used by `hotspotctl`) |
| App side | `macos/Runner/HelperClient.swift` (SMAppService + XPC client), used by `NetworkBridge.swift` |
| Build | Runner build phase "Embed privileged helper" → `macos/scripts/embed_helper.sh` |

## Lifecycle

1. **Install.** Settings → Background service → *Install*. The app calls `SMAppService.daemon(plistName:).register()`. macOS adds a background item and asks the user to allow it in **System Settings → General → Login Items & Extensions**. The app opens that pane for them.
2. **Run.** Once approved, launchd starts the helper at boot (`RunAtLoad`) and restarts it if it exits (`KeepAlive`). It keeps running when the app is closed.
3. **Background loop**, every 3 s:
   - After boot, after a helper restart, or when Internet Sharing comes back with a new interface or subnet, it applies all stored policies. PF and dummynet state does not survive a reboot.
   - When a managed device's addresses change (DHCP, IPv6 privacy addresses), it rewrites only that device's PF table.
   - Every 15 s, and after any change, it verifies against the kernel. If rules or pipes have vanished (for example because someone flushed PF), it re-applies, at most once a minute.
4. **Uninstall.** Settings → *Uninstall*. The helper first removes everything the app owns: its anchor, tables, pipes and its pf reference. Only then does the app call `unregister()`. If the rules can't be removed, the app asks before forcing the uninstall, and tells the user how to clean up with `sudo hotspotctl restore --forget`.

Stopping the helper (SIGTERM) leaves kernel rules in place on purpose, because enforcement must survive a helper restart. Nothing survives a reboot until the helper re-applies it.

## Traffic history (Phase 6)

The helper keeps recording while the app is closed. It writes to `/Library/Application Support/MacHotspotManager/history.sqlite`.

| Table | Contents |
|---|---|
| `usage(bucket, device, down, up)` | Bytes per 15-minute bucket (UTC epoch seconds). 15 minutes divides every timezone offset, so local days are exact even at +5:30 or +5:45. |
| `devices(id, hostname, first_seen, last_seen)` | Hostnames, so history stays readable after a device leaves. |
| `meta` | Schema version and `retentionDays` (default 90). |

**Sources**, sampled every 3 s:

| `device` | Source |
|---|---|
| `*` | The LAN bridge's 64-bit counters: the whole hotspot. Out means download. |
| `mac:…` | The managed device's dummynet pipe counters. |

Unmanaged devices have no pipes, so they are not stored per device. The app shows them as **Other devices**, computed per bucket as total minus managed and never negative. That row also contains client↔Mac traffic such as DNS, which the pipes exclude.

**Writes.** Counters become deltas. The first sample after a start is only a baseline, and a counter that goes backwards (interface or pipe recreated) counts from zero. Deltas accumulate in memory and are written in one transaction a minute and on SIGTERM. Traffic is lost between the last write and a crash or power cut, up to about 1 minute. If writes keep failing, the in-memory buffer is capped.

**Retention.** Old data is pruned every 6 hours and whenever retention changes. Rollback journal mode (not WAL) means the app needs only read permission.

**Privacy.** The file is 0644, like the policy store, so any local user can read the byte counts per MAC. Uninstalling the helper keeps the history. Settings → *Delete history…* clears it.

**Not recorded:** anything while the helper isn't running, or while Internet Sharing is off.

## Global budget and schedules (Phase 7)

**Global budget.** macOS dummynet sends a packet through one pipe per PF pass, so a parent pipe above the per-device pipes cannot be built. The helper enforces the budget with the per-device pipes it already verifies:

- While a budget is set, every present client (in the neighbour cache or holding an active DHCP lease) gets its own pipes. Clients that had no policy are added as `auto` policies, which are removed again when they leave or the budget is turned off. Joining clients are covered within one tick (3 s).
- Each direction's budget is split into per-device **shares** (`BudgetAllocator`). The split is max-min fair over measured demand, and the rest is given out as headroom, so idle devices can start a page load straight away. Blocked devices take no share.
- Every tick the helper reads the pipe counters. When a device pushes against its share, or a share is mostly unused, it re-splits and reconfigures only the pipes that changed (`dnctl pipe N config`, no PF reload). Changes under about 10 % are ignored.
- A device's pipe runs at the tighter of its own limit and its share. **The shares never add up to more than the budget**, so the total stays within it (rounding is downward, to 1 kbit/s).
- Status (`HelperBudgetReport`): `enforced` is true only when every present client is covered, the shares fit and the covered pipes verified.

**Schedules.** Rules (`ScheduleRule`) live in the policy store next to the policies. Each tick the helper works out which rules are active in local time. When that changes, it re-applies through `PolicyEngine.mutate`, so a block starts within ~3 s and its open connections are killed. The active effect is stored on the device (`schedule`), so rendering and verification never depend on the clock. A scheduled device gets pipes even when it has no manual policy.

`hotspotctl budget`, `hotspotctl schedule add|remove|enable|disable` and `hotspotctl policies` use the same code path.

| # | Steps | Pass when |
|---|---|---|
| B1 | Bandwidth Control → budget 20 Mbps down. Two phones run speed tests at once. | Pill shows **Enforced**. Combined ≈ 20 Mbps, each ≈ 10. `sudo hotspotctl policies` shows shares adding up to ≤ 20M. |
| B2 | Stop one phone's test. | Within ~6 s the other climbs towards 20 Mbps. |
| B3 | Phone A has its own 5 Mbps limit, budget 20. Both test. | A ≈ 5, B ≈ 15. |
| B4 | A third phone joins while B1 runs. | Covered within ~3 s, and the total stays ≈ 20. |
| B5 | Turn the budget off. | Auto policies are gone (`hotspotctl policies`), and speeds return to normal. |
| S1 | Schedule: block phone, today, now+1 min → now+3 min. Quit the app. | The phone loses internet at the start minute (within ~3 s, including open connections) and gets it back at the end. |
| S2 | Schedule a limit on a phone that has its own limit. | During the window the card shows *Schedule active*, and a speed test matches the schedule's limit. After it, the own limit applies again. |
| S3 | Reboot inside a window. | The schedule applies as soon as sharing is up, without opening the app. |

## Security model

- **Tiny surface.** The XPC surface is one method, `perform(Data) -> Data`. JSON is decoded into typed `HelperRequest` values: a command enum, a MAC address and integer rates.
  - There is no command that takes a path, a shell string or free text for pfctl.
  - Requests over 128 KB are refused (room for 200 schedules).
  - Rates are re-validated (0, or 8 kbit/s to 4 Gbit/s). MACs must be unicast. Schedule ids are `[A-Za-z0-9_.-]{1,64}`, and days and minutes are range-checked.
  - pfctl and dnctl run with absolute paths and argv arrays (`SystemTool`), never through a shell.
- **The helper accepts only its own app.** For each connection it computes the designated requirement of the `.app` bundle that contains it. It then calls `setCodeSigningRequirement` with that requirement, `identifier "com.machotspotmanager.app"`, and (when the helper itself has a Team ID) `certificate leaf[subject.OU] = TEAM`. The XPC runtime disconnects any other process before a message reaches the helper.
- **The app accepts only its own helper.** It pins the embedded `hotspot-helper` binary the same way, and connects with `NSXPCConnection.Options.privileged`.
- **No `sudo` and no admin prompt in the app.** macOS's Login Items approval is the only consent step.
- **Development builds.** These are ad-hoc signed, so the requirement is an exact cdhash. That's secure, but **every rebuild breaks the connection to the running helper**. launchd keeps running the old binary, and the app refuses it because it no longer matches the binary on disk. Settings shows *Not responding: Couldn't communicate with a helper application*. Use Settings → *Reinstall* after each rebuild that changes the helper.
  - The bundle under `build/` is user-writable, so anything running as the user could replace the helper binary that launchd runs as root.
  - Only install development builds on your own machine.
  - Release builds belong in `/Applications` (root-owned), signed with a Developer ID and notarized.

## Signing

Debug builds sign ad-hoc (`CODE_SIGN_IDENTITY = -`), and `embed_helper.sh` signs the helper with the same identity, using hardened runtime. For Release, set `DEVELOPMENT_TEAM` and a Developer ID identity on the Runner target. The script picks up `EXPANDED_CODE_SIGN_IDENTITY` automatically, and both peers then also pin the Team ID.

> **Open question H0:** some macOS versions refuse to launch an `SMAppService` daemon from an ad-hoc signed app. In that case the status goes to *enabled*, but the helper never answers, and `launchctl print system/com.machotspotmanager.helper` shows a code-signing or launch-constraint error. The fix is to sign with your Apple Development team: select a team in Xcode → Runner → Signing & Capabilities, then rebuild and reinstall.

## Diagnostics

```bash
# Is launchd running it?
sudo launchctl print system/com.machotspotmanager.helper | head -30
# Helper and app logs
log show --last 15m --predicate 'subsystem BEGINSWITH "com.machotspotmanager"' --info
# What the kernel holds (the helper and hotspotctl share the same state file)
sudo hotspotctl verify
sudo hotspotctl policies
# Background item registration
sfltool dumpbtm | grep -A8 -i machotspotmanager
```

## Acceptance tests (need you at the Mac)

Run the Phase 1 tests ([phase1-test-plan.md](phase1-test-plan.md)) first, or alongside these, especially **T2** (download limiting).

| # | Steps | Pass when |
|---|---|---|
| H1 | Settings → Install. Approve in Login Items. | Status goes Not installed → Needs approval → **Running** with a pid. `launchctl print` shows the job running as root. |
| H2 | Devices → set 5 Mbps down / 2 Mbps up on a phone. Run a speed test on the phone. | Card shows **Verified**. The speed test reads about 5 / 2 Mbps. The card shows live per-device rates close to the speed-test numbers. |
| H3 | Same phone downloads a large file for 30 s. | Stays **Verified**. If it flips to **Not verified** with "download traffic is bypassing the shaper", Q1 is confirmed. Try the T2 step 2 alternative (`sudo hotspotctl hook --down ap1`). The helper honours the hook because it shares the state file, and it should return to **Verified**. Report which hook works. |
| H4 | Block the phone. | Its browsing stops within seconds, including connections already open. Unblock restores it. |
| H5 | Quit the app. Re-run the speed test. | The limit still applies. |
| H6 | Reboot the Mac. Turn Internet Sharing on. Don't open the app. | Within about 5 s of sharing coming up, `sudo hotspotctl verify` shows VERIFIED. |
| H7 | Turn Internet Sharing off and on again. | Limits come back on their own (helper log: "sharing context changed"). |
| H8 | Phone renews DHCP or rotates its IPv6 address. | The limit follows the new address (`sudo hotspotctl verify` shows the new address in the table). |
| H9 | `sudo pfctl -a com.apple/990.MacHotspotManager -F all`, then wait 60 s. | The helper re-applies (log: "drifted"). |
| H10 | Settings → Uninstall. | Every rule is gone: `sudo pfctl -a com.apple/990.MacHotspotManager -s all` is empty and `sudo dnctl pipe show` shows no 4xxxx pipes. Status is Not installed. The helper process is gone. |
| H11 | From another ad-hoc-signed binary, connect to `com.machotspotmanager.helper`. | The connection is invalidated: the helper log shows nothing executed. |
| H12 | With the helper running, browse on two phones (one limited) for 5 min. | Analytics → Today shows a total close to what the dashboard's live chart suggested. "Data usage by device" lists the limited phone plus **Other devices**. |
| H13 | Quit the app for 15 min while a phone streams video. Reopen. | That traffic appears in Today. It was recorded while the app was closed. |
| H14 | `sudo launchctl kill TERM system/com.machotspotmanager.helper`. | The log shows "flushing history". At most a few seconds of traffic are lost. |
| H15 | Settings → Keep traffic history → 7 days, then Delete history. | Both take effect: Analytics shows "No traffic recorded". `ls -l` on the database shows it still owned by root, mode 0644. |
