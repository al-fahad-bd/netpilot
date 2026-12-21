# Flutter ↔ native protocol, v3

This is the protocol between the Flutter app and its Swift side. The XPC protocol between the app and the privileged helper is described in [helper.md](helper.md).

| Side | Code |
|---|---|
| Flutter | `lib/data/native/native_network_backend.dart` |
| Swift | `macos/Runner/NetworkBridge.swift` (wraps `HotspotCore` in `native/`) and `macos/Runner/HelperClient.swift` (SMAppService + XPC) |

Channels:
- **MethodChannel** `com.machotspotmanager/network`: requests and replies.
- **EventChannel** `com.machotspotmanager/traffic`: live traffic, about one event per second.

The app calls `getProtocolVersion` at startup. If the version isn't `3`, the app refuses to use the bridge and shows the error.

**Changes from v2:** global budget (`getGlobalBudget`, `setGlobalBudget`) and schedules (`getSchedules`, `setSchedules`), both enforced by the helper; schedule and budget-share fields on devices; `supportsGlobalBudget` and `supportsScheduling` are true whenever the helper answers. The helper XPC protocol is v3 too, so an older installed helper must be reinstalled.

**Changes from v1:** service management methods; per-device traffic from the helper; `policyProblems` on devices; real policy replies; the new error codes `NOT_FOUND`, `HELPER_OUTDATED` and `APPLY_FAILED`.

## Privilege model

The app runs as the logged-in user and **never as root**. Enforcement belongs to the privileged helper, a launchd daemon embedded in the app bundle and registered with `SMAppService` (see [helper.md](helper.md)).

| Data / action | Source | Without helper | With helper |
|---|---|---|---|
| Sharing context, clients, reachability, aggregate throughput | files, sysctl, `NWPathMonitor` | yes | yes |
| Desired policies | `/Library/Application Support/MacHotspotManager/shaper-state.json` (0644) | read-only | read-only (helper writes) |
| Apply / remove / block / restore | helper → pfctl, dnctl | `HELPER_UNAVAILABLE` | yes |
| Kernel verification per device | helper → `PFDummynetShaper.verify` | `policyVerified: false` | yes |
| Per-device rates | dummynet pipe counters, via the helper | `perDeviceAvailable: false` | managed devices only |

"Managed" means the device has a stored policy: it is limited or blocked now, or was before. Unmanaged devices have no pipes, so they have no per-device counters. The UI shows "—" for them.

**History.** The helper records history into `/Library/Application Support/MacHotspotManager/history.sqlite` (root-owned, mode 0644), in 15-minute buckets, written once a minute. The bridge reads the file read-only and needs no XPC for that. Only retention changes and clearing go through the helper. See [helper.md](helper.md#traffic-history-phase-6).

## Methods

All arguments and results are maps or lists of standard codec types. Rates are integer **bits per second**, where `0` means unlimited. Timestamps are milliseconds since the epoch.

| Method | Args | Result |
|---|---|---|
| `getProtocolVersion` | none | `{version: 3}` |
| `getNetworkStatus` | none | The status fields below. |
| `getNetworkInterfaces` | none | A list of `{name, role, macAddress?, addresses[], isUp, bytesIn, bytesOut}` |
| `getConnectedDevices` | none | A list of device objects (below). |
| `getShaperCapabilities` | none | `{backendName, available, supportsDownloadLimit, supportsUploadLimit, supportsBlocking, supportsGlobalBudget, supportsScheduling, isSimulated, notes[]}`. `available` is true exactly when the helper answers. |
| `getActivePolicies` | none | A list of `{deviceId, downloadLimitBps, uploadLimitBps, isEnabled, blocked, updatedAt}` |
| `getServiceStatus` | none | A service status (below). |
| `installService` | none | Registers the daemon and returns the service status. If approval is needed, it also opens System Settings → Login Items. |
| `uninstallService` | `{force?}` | First asks the helper to remove every kernel object the app owns, then unregisters it. Without `force`, an unremovable rule aborts with `APPLY_FAILED`. |
| `openServiceSettings` | none | Opens System Settings → General → Login Items & Extensions. |
| `getTrafficStatistics` | none | One traffic event (below). |
| `getHistoryStatus` | none | `{available, recording, retentionDays, oldest?, sizeBytes, error?}`. `available` means the database exists. `recording` means the helper is running now. |
| `getDailyUsage` | `{from, to, deviceId?}` | A list of `{day, downloadedBytes, uploadedBytes}`, one per local calendar day in [from-day, to-day], with zeros included. The list is empty when no database exists. If `deviceId` is omitted you get the whole hotspot. `*other` returns traffic not measured per device. |
| `getDeviceUsage` | `{from, to}` | A list of `{deviceId, name, downloadedBytes, uploadedBytes}`, largest first. Includes the `*other` row "Other devices". |
| `setHistoryRetention` | `{days}` | Sets retention (7–3650 days) through the helper and prunes now. Returns the history status. |
| `clearHistory` | none | Deletes all history through the helper. Returns the history status. |
| `applyDeviceLimit` | `{deviceId, downloadLimitBps, uploadLimitBps}` | A policy reply (below). |
| `removeDeviceLimit` | `{deviceId}` | A policy reply. The device stays managed with unlimited pipes, so its usage is still measured. |
| `blockDevice` / `unblockDevice` | `{deviceId}` | A policy reply. |
| `forgetDevice` | `{deviceId}` | A policy reply. Removes the device's policy and pipes. |
| `restoreDefaults` | none | `null`. Removes all app-owned kernel objects and forgets all policies. |
| `getGlobalBudget` | none | A budget status (below). Readable without the helper. |
| `setGlobalBudget` | `{downloadBps, uploadBps}` | A budget status. `0` removes the cap in that direction; `0`/`0` turns the budget off. Needs the helper. |
| `getSchedules` | none | A list of schedule objects (below), read from the policy store. |
| `setSchedules` | `{schedules: [...]}` | Replaces every rule atomically (at most 200) and returns the stored list. Needs the helper. |

### Budget status
```json
{ "downloadBps": 40000000, "uploadBps": 10000000, "active": true, "enforced": true,
  "allocatedDownloadBps": 39999000, "allocatedUploadBps": 9999000,
  "coveredClients": 3, "uncoveredClients": 0, "problems": [] }
```
`enforced` is true only when every present client has pipes, the shares stay within the budget and each covered device's pipes verified against the kernel. `problems` says what is missing.

### Schedule object
```json
{ "id": "1734790000000", "deviceId": "mac:d2:7a:39:06:05:df", "days": 62,
  "startMinute": 1320, "endMinute": 420, "action": "block",
  "downloadBps": 0, "uploadBps": 0, "enabled": true, "active": false }
```
`days` is a weekday bitmask: bit 0 = Sunday … bit 6 = Saturday (127 every day, 62 weekdays, 65 weekends). Minutes count from local midnight. The window is [start, end); `end <= start` runs past midnight and belongs to the day it started; `start == end` is the whole day. While active, a `limit` rule replaces the device's own limit (`0` = unlimited) and a `block` rule blocks it. Several active limits combine to the tightest per direction; a block wins. `active` is computed when read.

`deviceId` is always `mac:aa:bb:cc:dd:ee:ff`. IP addresses are never used as identity.

### Policy reply
```json
{ "success": true, "verified": false,
  "problems": ["download traffic is bypassing the shaper: ..."],
  "errorMessage": "download traffic is bypassing the shaper: ..." }
```
A reply with `success: true` means the policy is stored and applied. `verified` is true only when the kernel matches it. The UI shows **Verified** or **Not verified** with the reasons, and never assumes success.

### Service status
```json
{ "state": "enabled", "embedded": true, "running": true,
  "version": "0.5.0", "pid": 412, "startedAt": 1797000000000,
  "managedDevices": 2, "error": null, "lastError": null }
```

| Field | Meaning |
|---|---|
| `state` | `SMAppService.Status`: `notRegistered`, `requiresApproval`, `enabled` or `notFound`. `notFound` is what macOS reports before the first registration. |
| `running` | The helper answered over XPC just now. |
| `error` | Why an enabled helper did not answer. |
| `lastError` | The last failure of the helper's background re-apply loop. |

### Status fields (`getNetworkStatus`)

| Field | Value |
|---|---|
| `internetAvailable`, `internetSharingEnabled` | bool |
| `wifiInterfaceAvailable`, `ethernetInterfaceAvailable` | bool |
| `trafficShapingAvailable`, `helperServiceRunning` | bool. Both are true exactly when the helper answers. |
| `upstreamInterface`, `lanInterface`, `subnet`, `gateway` | string or null |

### Device object
```json
{
  "id": "mac:d2:7a:39:06:05:df",
  "name": null,
  "hostname": "Pixel-7",
  "ipAddress": "192.168.2.77",
  "ipv6": ["fd58:cef:d427:203d::77"],
  "macAddress": "d2:7a:39:06:05:df",
  "isConnected": true,
  "isBlocked": false,
  "limitEnabled": true,
  "downloadLimitBps": 5000000,
  "uploadLimitBps": 2000000,
  "hasStoredPolicy": true,
  "autoManaged": false,
  "scheduleActive": false,
  "scheduleBlocked": false,
  "scheduleDownloadBps": 0,
  "scheduleUploadBps": 0,
  "budgetDownloadBps": 12000000,
  "budgetUploadBps": null,
  "policyVerified": true,
  "policyProblems": [],
  "leaseExpires": 1797000000000
}
```

`policyVerified` comes from the helper's most recent verification, which runs every 15 s and after every change. Without the helper it is always `false`, and `policyProblems` says so.

### Traffic event (EventChannel)
```json
{
  "timestamp": 1797000000000,
  "sharingActive": true,
  "totalDownloadBps": 12500000,
  "totalUploadBps": 4200000,
  "perDeviceAvailable": true,
  "devices": [
    {"deviceId": "mac:d2:7a:39:06:05:df", "downloadBps": 4980000, "uploadBps": 120000,
     "downloadedBytes": 81234567, "uploadedBytes": 2345678}
  ]
}
```

- **Totals** come from the LAN bridge counters. Download means bridge *out* bytes and upload means bridge *in* bytes.
- **Per-device values** come from each managed device's dummynet pipes. The byte counters restart when a pipe is reconfigured, and a reset is never shown as negative traffic.

## Errors

Every error is a `FlutterError` / `PlatformException` with one of these codes:

| Code | Meaning |
|---|---|
| `INVALID_ARGUMENT` | A bad `deviceId`, or a rate that isn't `0` and isn't between 8 000 and 4 000 000 000 bit/s. Checked in the bridge and again in the helper. |
| `SHARING_INACTIVE` | Internet Sharing is off. `getConnectedDevices` maps this to an empty list. |
| `NOT_FOUND` | `forgetDevice` was called for a device that is not managed. |
| `HELPER_UNAVAILABLE` | The helper is not installed, not approved, or not answering. The message says which. `details.command` holds the equivalent `hotspotctl` command. |
| `HELPER_OUTDATED` | The helper speaks a different XPC protocol version. Reinstall it. |
| `APPLY_FAILED` | The helper could not apply the change, or uninstall could not remove the rules. |
| `UNKNOWN_METHOD` | The method is not part of v3. |
| `UNSUPPORTED_PROTOCOL` | Raised on the Dart side when the bridge's version differs. |
| `INTERNAL` | Any other failure. The message carries the cause. |

Policy calls never throw to the UI. They return a `PolicyResult`, and on failure the UI rolls back any optimistic change.
