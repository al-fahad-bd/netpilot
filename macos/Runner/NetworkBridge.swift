import Cocoa
import FlutterMacOS
import HotspotCore
import Network
import os

/// Flutter <-> HotspotCore bridge (protocol v3, see docs/protocol.md).
///
/// Runs as the logged-in user, never as root. Everything readable without
/// privileges (sharing context, clients, interface counters, the desired-policy
/// store) is served directly. Enforcement and per-device counters go through the
/// privileged helper (HelperClient). Without a running helper, policy changes are
/// validated and then rejected with HELPER_UNAVAILABLE, so the UI can never show a
/// limit that is not enforced.
final class NetworkBridge: NSObject, FlutterStreamHandler {
  static let protocolVersion = 3
  static let methodChannelName = "com.machotspotmanager/network"
  static let eventChannelName = "com.machotspotmanager/traffic"

  private static var shared: NetworkBridge?
  private static let log = Logger(subsystem: "com.machotspotmanager.app", category: "bridge")

  /// All native work happens here, off the platform (UI) thread.
  private let queue = DispatchQueue(label: "com.machotspotmanager.bridge", qos: .userInitiated)
  private let pathMonitor = NWPathMonitor()
  private var internetAvailable = false

  // Event stream state (touched only on `queue`).
  private var timer: DispatchSourceTimer?
  private var sink: FlutterEventSink?
  /// Recent counter readings. macOS updates interface counters in bursts, so a
  /// 1-second difference alternates between ~0 and ~2x the real rate (a sawtooth
  /// in the chart). Rates are measured over a short sliding window instead.
  private var counterWindow: [(time: Date, rx: UInt64, tx: UInt64, iface: String)] = []
  private static let rateWindow: TimeInterval = 3
  private var lastPipeSample: (time: Date, bytes: [String: (down: UInt64, up: UInt64)])?
  private var cachedContext: (context: SharingContext?, at: Date)?
  private let helper = HelperClient()

  static func register(with registrar: FlutterPluginRegistrar) {
    let bridge = NetworkBridge()
    shared = bridge
    let methods = FlutterMethodChannel(name: methodChannelName, binaryMessenger: registrar.messenger)
    methods.setMethodCallHandler { call, result in bridge.handle(call, result) }
    FlutterEventChannel(name: eventChannelName, binaryMessenger: registrar.messenger).setStreamHandler(bridge)
    bridge.pathMonitor.pathUpdateHandler = { [weak bridge] path in
      bridge?.internetAvailable = path.status == .satisfied
    }
    bridge.pathMonitor.start(queue: bridge.queue)
  }

  // MARK: - Method channel

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    queue.async {
      let reply: Any?
      do {
        reply = try self.dispatch(call.method, args)
      } catch let e as BridgeError {
        reply = e.flutterError
      } catch {
        reply = BridgeError.internalFailure("\(error)").flutterError
      }
      DispatchQueue.main.async { result(reply) }
    }
  }

  private func dispatch(_ method: String, _ args: [String: Any]) throws -> Any? {
    switch method {
    case "getProtocolVersion":
      return ["version": Self.protocolVersion]
    case "getNetworkStatus":
      return networkStatus()
    case "getNetworkInterfaces":
      return try interfaces()
    case "getConnectedDevices":
      return try devices()
    case "getShaperCapabilities":
      return capabilities()
    case "getActivePolicies":
      return policies()
    case "getServiceStatus":
      return serviceStatus(maxAge: 0)
    case "installService":
      let state = try helper.register()
      if state == .requiresApproval { helper.openSystemSettings() }
      return serviceStatus(maxAge: 0)
    case "uninstallService":
      return try uninstallService(force: args["force"] as? Bool ?? false)
    case "openServiceSettings":
      helper.openSystemSettings()
      return nil
    case "getTrafficStatistics":
      return trafficSnapshot()
    case "getHistoryStatus":
      return historyStatus()
    case "getDailyUsage":
      return try dailyUsage(args)
    case "getDeviceUsage":
      return try deviceUsage(args)
    case "setHistoryRetention":
      guard let days = args["days"] as? Int, HistoryStore.retentionRange.contains(days) else {
        throw BridgeError.invalidArgument(
          "days must be \(HistoryStore.retentionRange.lowerBound)–\(HistoryStore.retentionRange.upperBound)")
      }
      try requireHelper(cli: "(history settings need the background service)")
      _ = try checked(helper.send(HelperRequest(.configureHistory, retentionDays: days)))
      return historyStatus()
    case "clearHistory":
      try requireHelper(cli: "sudo rm \"\(HistoryStore.path)\"")
      _ = try checked(helper.send(HelperRequest(.clearHistory)))
      return historyStatus()
    case "applyDeviceLimit":
      let mac = try deviceMAC(args)
      let down = try bps(args, "downloadLimitBps")
      let up = try bps(args, "uploadLimitBps")
      return try policy(HelperRequest(.setLimit, mac: mac.description, downloadBps: down, uploadBps: up), mac,
        cli: "sudo hotspotctl limit \(mac) --down \(down == 0 ? "unlimited" : String(down)) --up \(up == 0 ? "unlimited" : String(up))")
    case "removeDeviceLimit":
      let mac = try deviceMAC(args)
      return try policy(HelperRequest(.removeLimit, mac: mac.description), mac, cli: "sudo hotspotctl unlimit \(mac)")
    case "blockDevice":
      let mac = try deviceMAC(args)
      return try policy(HelperRequest(.block, mac: mac.description), mac, cli: "sudo hotspotctl block \(mac)")
    case "unblockDevice":
      let mac = try deviceMAC(args)
      return try policy(HelperRequest(.unblock, mac: mac.description), mac, cli: "sudo hotspotctl unblock \(mac)")
    case "forgetDevice":
      let mac = try deviceMAC(args)
      return try policy(HelperRequest(.forget, mac: mac.description), mac, cli: "sudo hotspotctl forget \(mac)")
    case "getGlobalBudget":
      return budgetStatus(report: helper.probe(maxAge: 3).running ? helper.cachedSnapshot?.budget : nil)
    case "setGlobalBudget":
      let down = try bps(args, "downloadBps")
      let up = try bps(args, "uploadBps")
      try requireHelper(cli: "sudo hotspotctl budget --down \(down == 0 ? "unlimited" : String(down)) --up \(up == 0 ? "unlimited" : String(up))")
      let r = try checked(helper.send(HelperRequest(.setBudget, downloadBps: down, uploadBps: up)))
      helper.invalidateProbeCache()
      return budgetStatus(report: r.budget)
    case "getSchedules":
      return ((try? PolicyStore.load())?.schedules ?? []).map(scheduleJSON)
    case "setSchedules":
      guard let list = args["schedules"] as? [[String: Any]] else {
        throw BridgeError.invalidArgument("schedules must be a list")
      }
      let rules = try list.map(parseSchedule)
      guard rules.count <= ScheduleRule.maxRules else { throw BridgeError.invalidArgument("at most \(ScheduleRule.maxRules) schedules") }
      try requireHelper(cli: "sudo hotspotctl schedule add …")
      _ = try checked(helper.send(HelperRequest(.setSchedules, schedules: rules)))
      helper.invalidateProbeCache()
      return ((try? PolicyStore.load())?.schedules ?? []).map(scheduleJSON)
    case "restoreDefaults":
      try requireHelper(cli: "sudo hotspotctl restore --forget")
      _ = try checked(helper.send(HelperRequest(.restore)))
      return nil
    default:
      throw BridgeError.unknownMethod(method)
    }
  }

  // MARK: - Helper-backed operations

  private func requireHelper(cli: String) throws {
    let probe = helper.probe(maxAge: 2)
    guard !probe.running else { return }
    let message: String
    switch helper.state {
    case .notRegistered, .notFound:
      message = "The background service is not installed. Install it in Settings to change limits."
    case .requiresApproval:
      message = "Approve NetPilot in System Settings → General → Login Items & Extensions to change limits."
    case .enabled:
      message = "The background service is installed but not responding (\(probe.error ?? "unknown")). Try Reinstall in Settings."
    }
    throw BridgeError.helperUnavailable(message: message, command: cli)
  }

  private func checked(_ r: HelperResponse) throws -> HelperResponse {
    guard r.ok else {
      switch r.errorCode {
      case .invalidArgument?: throw BridgeError.invalidArgument(r.error ?? "rejected by helper")
      case .sharingInactive?: throw BridgeError.notSharing
      case .notFound?: throw BridgeError.notFound(r.error ?? "not managed")
      case .unsupportedProtocol?: throw BridgeError.helperOutdated(r.error ?? "")
      default: throw BridgeError.applyFailed(r.error ?? "helper failed")
      }
    }
    return r
  }

  /// Sends a policy change; the reply carries the helper's kernel verification.
  private func policy(_ request: HelperRequest, _ mac: MACAddress, cli: String) throws -> [String: Any] {
    try requireHelper(cli: cli)
    let r = try checked(helper.send(request))
    helper.invalidateProbeCache()
    if request.command == .forget {
      return ["success": true, "verified": true, "problems": [] as [String]]
    }
    guard let report = r.report(for: mac) else {
      return ["success": true, "verified": false, "errorMessage": "policy stored but missing from the helper's report"]
    }
    return [
      "success": true,
      "verified": report.verified,
      "problems": report.problems,
      "errorMessage": report.verified ? NSNull() : report.problems.joined(separator: "; ") as Any,
    ]
  }

  private func serviceStatus(maxAge: TimeInterval) -> [String: Any] {
    let probe = helper.probe(maxAge: maxAge)
    let r = probe.response
    let compatible = r.map { $0.protocolVersion == HelperIdentity.protocolVersion } ?? true
    return [
      "state": helper.state.rawValue,
      "embedded": helper.isEmbedded,
      // Ad-hoc builds cannot launch the daemon again after a rebuild (AMFI launch constraint).
      "teamSigned": CodeSigning.ownTeamIdentifier() != nil,
      "running": probe.running && compatible,
      "version": r?.helperVersion as Any,
      "pid": r?.pid.map(Int.init) as Any,
      "startedAt": r?.startedAt.map { Int($0.timeIntervalSince1970 * 1000) } as Any,
      "managedDevices": r?.devices.count ?? 0,
      "error": (helper.state == .enabled ? probe.error : nil) as Any,
      "lastError": r?.lastError as Any,
    ]
  }

  /// Kernel cleanup first (while the helper can still do it), then unregister.
  private func uninstallService(force: Bool) throws -> [String: Any] {
    if helper.probe(maxAge: 0).running {
      do {
        _ = try checked(helper.send(HelperRequest(.restore)))
      } catch where !force {
        throw BridgeError.applyFailed("Could not remove the app's network rules, so the service was left installed: \(error)")
      }
    } else if helper.state == .enabled && !force {
      throw BridgeError.applyFailed(
        "The service is not responding, so its network rules cannot be removed first. "
          + "Uninstall anyway, then run: sudo hotspotctl restore --forget")
    }
    try helper.unregister()
    return serviceStatus(maxAge: 0)
  }

  // MARK: - History (read-only; written by the helper)

  /// nil when the helper has never recorded anything (no database yet).
  private func historyStore() -> HistoryStore? {
    guard FileManager.default.fileExists(atPath: HistoryStore.path) else { return nil }
    return try? HistoryStore(readOnly: true)
  }

  private func historyStatus() -> [String: Any] {
    let recording = helper.probe(maxAge: 3).running
    let error = helper.cachedSnapshot?.historyError
    guard let store = historyStore() else {
      return ["available": false, "recording": recording, "retentionDays": HistoryStore.defaultRetentionDays,
              "error": error as Any]
    }
    let size = (try? FileManager.default.attributesOfItem(atPath: HistoryStore.path)[.size] as? Int) ?? 0
    return [
      "available": true,
      "recording": recording,
      "retentionDays": (try? store.retentionDays()) ?? HistoryStore.defaultRetentionDays,
      "oldest": ((try? store.oldestBucket()) ?? nil).map { Int($0) * 1000 } as Any,
      "sizeBytes": size,
      "error": error as Any,
    ]
  }

  /// [from-day 00:00, to-day + 1 day) in the user's current calendar.
  private func dayRange(_ args: [String: Any]) throws -> (Date, Date) {
    guard let f = args["from"] as? Int, let t = args["to"] as? Int, f <= t else {
      throw BridgeError.invalidArgument("from/to must be epoch milliseconds with from <= to")
    }
    let cal = Calendar.current
    let from = cal.startOfDay(for: Date(timeIntervalSince1970: Double(f) / 1000))
    let toDay = cal.startOfDay(for: Date(timeIntervalSince1970: Double(t) / 1000))
    guard let to = cal.date(byAdding: .day, value: 1, to: toDay) else { throw BridgeError.invalidArgument("bad to") }
    return (from, to)
  }

  private func dailyUsage(_ args: [String: Any]) throws -> [[String: Any]] {
    guard let store = historyStore() else { return [] }
    let (from, to) = try dayRange(args)
    let device = args["deviceId"] as? String
    let rows = HistoryStore.series(try store.rows(from: from, to: to), device: device)
    return HistoryStore.daily(rows, from: from, to: to, calendar: .current).map {
      ["day": Int($0.day.timeIntervalSince1970 * 1000),
       "downloadedBytes": Int(clamping: $0.down), "uploadedBytes": Int(clamping: $0.up)]
    }
  }

  private func deviceUsage(_ args: [String: Any]) throws -> [[String: Any]] {
    guard let store = historyStore() else { return [] }
    let (from, to) = try dayRange(args)
    let names = (try? store.hostnames()) ?? [:]
    return HistoryStore.perDevice(try store.rows(from: from, to: to)).map {
      ["deviceId": $0.device,
       "name": $0.device == HistoryStore.otherDevice
         ? "Other devices" : names[$0.device] ?? String($0.device.dropFirst(4)),
       "downloadedBytes": Int(clamping: $0.down), "uploadedBytes": Int(clamping: $0.up)]
    }
  }

  // MARK: - Queries

  private func context(maxAge: TimeInterval = 0) -> SharingContext? {
    if let c = cachedContext, Date().timeIntervalSince(c.at) < maxAge { return c.context }
    let ctx = try? SharingContext.detect()
    cachedContext = (ctx, Date())
    return ctx
  }

  private func networkStatus() -> [String: Any] {
    let ctx = context()
    let ifaces = (try? NetworkInterfaces.list()) ?? []
    func up(_ name: String?) -> Bool {
      guard let name, let i = ifaces.first(where: { $0.name == name }) else { return false }
      return i.isUp && i.isRunning
    }
    let wifiUp = ctx.map { c in c.sharingDevices.contains(where: up) || ifaces.contains { $0.name.hasPrefix("ap") && $0.isUp } } ?? false
    let upstream = ctx?.upstreamInterface
    let helperRunning = helper.probe(maxAge: 3).running
    return [
      "internetAvailable": internetAvailable,
      "internetSharingEnabled": ctx != nil,
      "wifiInterfaceAvailable": wifiUp,
      "ethernetInterfaceAvailable": up(upstream) && (ifaces.first { $0.name == upstream }?.ipv4.isEmpty == false),
      "trafficShapingAvailable": helperRunning,
      "helperServiceRunning": helperRunning,
      "upstreamInterface": upstream as Any,
      "lanInterface": ctx?.lanInterface as Any,
      "subnet": ctx.map { "\($0.subnet)" } as Any,
      "gateway": ctx.map { "\($0.gateway)" } as Any,
    ]
  }

  private func interfaces() throws -> [[String: Any]] {
    let ctx = context()
    let all = try NetworkInterfaces.list()
    func role(_ i: NetworkInterface) -> String? {
      guard let ctx else { return nil }
      if i.name == ctx.upstreamInterface { return "Upstream" }
      if i.name == ctx.lanInterface { return "Hotspot bridge" }
      if ctx.sharingDevices.contains(i.name) { return "Shared Wi-Fi radio" }
      if i.name.hasPrefix("ap") && i.isUp { return "Wi-Fi access point" }
      return nil
    }
    return all.compactMap { i in
      let r = role(i) ?? (i.isUp && !i.ipv4.isEmpty && i.name != "lo0" ? "Other" : nil)
      guard let r else { return nil }
      return [
        "name": i.name, "role": r, "macAddress": i.mac?.description as Any,
        "addresses": (i.ipv4 + i.ipv6.filter { !$0.isIPv6LinkLocal }).map(\.description),
        "isUp": i.isUp, "bytesIn": Int(clamping: i.bytesIn), "bytesOut": Int(clamping: i.bytesOut),
      ]
    }.sorted { ($0["role"] as! String) == "Other" ? false : ($1["role"] as! String) == "Other" }
  }

  /// Live clients plus any device that has a stored policy. Expired lease history
  /// is not returned (persistent device history arrives with SQLite in Phase 6).
  private func devices() throws -> [[String: Any]] {
    guard let ctx = context() else { throw BridgeError.notSharing }
    let clients = try ClientDiscovery.discover(context: ctx)
    let state = (try? PolicyStore.load()) ?? ShaperState()
    let policyByMAC = Dictionary(uniqueKeysWithValues: state.devices.map { ($0.mac, $0) })
    // Kernel verification exists only while the helper runs; otherwise nothing is "verified".
    let reports = helper.probe(maxAge: 2).running ? helper.cachedSnapshot?.devices ?? [] : []
    let reportByMAC = Dictionary(reports.compactMap { r in MACAddress(r.mac).map { ($0, r) } }, uniquingKeysWith: { a, _ in a })

    return clients
      .filter { $0.isConnected || ($0.lease?.isActive ?? false) || policyByMAC[$0.mac] != nil }
      .map { c in
        let p = policyByMAC[c.mac]
        let report = reportByMAC[c.mac]
        return [
          "id": c.deviceId,
          "name": p?.name as Any,
          "hostname": c.hostname as Any,
          "ipAddress": c.ipv4.first?.description as Any,
          "ipv6": c.ipv6.map(\.description),
          "macAddress": c.mac.description,
          "isConnected": c.isConnected,
          "isBlocked": p?.blocked ?? false,
          "limitEnabled": p?.limitEnabled ?? false,
          "downloadLimitBps": p?.downloadBps ?? 0,
          "uploadLimitBps": p?.uploadBps ?? 0,
          "hasStoredPolicy": p != nil,
          "autoManaged": p?.auto == true,
          "scheduleActive": p?.schedule != nil,
          "scheduleBlocked": p?.schedule?.blocked ?? false,
          "scheduleDownloadBps": p?.schedule?.downloadBps ?? 0,
          "scheduleUploadBps": p?.schedule?.uploadBps ?? 0,
          "budgetDownloadBps": p?.budgetDownloadBps as Any,
          "budgetUploadBps": p?.budgetUploadBps as Any,
          "policyVerified": report?.verified ?? false,
          "policyProblems": report?.problems ?? (p == nil ? [] : ["not verified: the background service is not running"]),
          "leaseExpires": c.lease?.expires.map { Int($0.timeIntervalSince1970 * 1000) } as Any,
        ] as [String: Any]
      }
  }

  private func policies() -> [[String: Any]] {
    let state = (try? PolicyStore.load()) ?? ShaperState()
    return state.devices.map {
      ["deviceId": $0.deviceId, "downloadLimitBps": $0.downloadBps, "uploadLimitBps": $0.uploadBps,
       "isEnabled": $0.limitEnabled, "blocked": $0.blocked,
       "updatedAt": Int($0.updatedAt.timeIntervalSince1970 * 1000)]
    }
  }

  private func capabilities() -> [String: Any] {
    let probe = helper.probe(maxAge: 3)
    let running = probe.running
    var notes: [String]
    if running {
      notes = [
        "Policies are applied by the background service (v\(probe.response?.helperVersion ?? "?")) and stay active while this app is closed and after restarts.",
        "A device shows Verified only when its PF rules, dummynet pipes and address table match the kernel. "
          + "If its uploads pass the shaper but downloads do not, it shows Not verified (networking.md Q1).",
        "Per-device rates are measured for managed devices (any device with a limit, block or schedule, "
          + "and every client while a global budget is set).",
        "Global budget: dummynet cannot nest pipes, so the service splits the budget between per-device pipes "
          + "and re-balances them by demand every 3 s. The shares never add up to more than the budget.",
        "Schedules run inside the service in local time, so they work while this app is closed and after a restart.",
      ]
      if let e = probe.response?.lastError { notes.append("Last background error: \(e)") }
    } else {
      switch helper.state {
      case .requiresApproval:
        notes = ["Waiting for approval in System Settings → General → Login Items & Extensions."]
      case .enabled:
        notes = ["The background service is installed but not responding: \(probe.error ?? "unknown error")."]
      default:
        notes = ["Install the background service in Settings to enforce limits. The app itself never runs as root."]
      }
      notes.append("Until then, `sudo hotspotctl` can apply policies from Terminal. The app shows them as \"Not verified\".")
    }
    return [
      "backendName": "PF + dummynet (privileged helper)",
      "available": running,
      "supportsDownloadLimit": running,
      "supportsUploadLimit": running,
      "supportsBlocking": running,
      "supportsGlobalBudget": running,
      "supportsScheduling": running,
      "isSimulated": false,
      "notes": notes,
    ]
  }

  // MARK: - Event channel (live traffic)

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    queue.async {
      self.sink = events
      self.counterWindow.removeAll()
      let t = DispatchSource.makeTimerSource(queue: self.queue)
      t.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(100))
      t.setEventHandler { [weak self] in self?.tick() }
      self.timer = t
      t.resume()
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    queue.async {
      self.timer?.cancel()
      self.timer = nil
      self.sink = nil
    }
    return nil
  }

  private func tick() {
    guard let sink else { return }
    let snapshot = trafficSnapshot()
    DispatchQueue.main.async { sink(snapshot) }
  }

  /// Aggregate hotspot throughput from the LAN bridge's 64-bit counters.
  /// Bridge "out" = towards clients = download; "in" = from clients = upload.
  /// Per-device rates come from the helper (perDeviceRates).
  private func trafficSnapshot() -> [String: Any] {
    let now = Date()
    var down = 0, up = 0
    var sharing = false
    if let ctx = context(maxAge: 10),
       let iface = (try? NetworkInterfaces.list())?.first(where: { $0.name == ctx.lanInterface }),
       let counters = (try? NetworkInterfaces.interfaceCounters())?[iface.index] {
      sharing = true
      // A new interface or a counter reset (interface recreated) starts over.
      if let last = counterWindow.last,
         last.iface != iface.name || counters.0 < last.rx || counters.1 < last.tx {
        counterWindow.removeAll()
      }
      counterWindow.append((now, counters.0, counters.1, iface.name))
      // Keep one reading at least `rateWindow` old as the baseline.
      while counterWindow.count > 2,
            now.timeIntervalSince(counterWindow[1].time) >= Self.rateWindow {
        counterWindow.removeFirst()
      }
      if let first = counterWindow.first {
        let dt = now.timeIntervalSince(first.time)
        if dt > 0.2 {
          down = Int(Double(counters.1 - first.tx) * 8 / dt)
          up = Int(Double(counters.0 - first.rx) * 8 / dt)
        }
      }
    } else {
      counterWindow.removeAll()
    }
    let perDevice = sharing ? perDeviceRates(now) : nil
    return [
      "timestamp": Int(now.timeIntervalSince1970 * 1000),
      "sharingActive": sharing,
      "totalDownloadBps": down,
      "totalUploadBps": up,
      "perDeviceAvailable": perDevice != nil,
      "devices": perDevice ?? [],
    ]
  }

  /// Rates for managed devices from their dummynet pipe byte counters (helper only).
  /// Unmanaged devices have no pipes and are simply absent from the list.
  private func perDeviceRates(_ now: Date) -> [[String: Any]]? {
    // Gate on the cached probe so a registered-but-dead helper costs one probe
    // every 5 s instead of a timeout on every tick.
    guard helper.probe(maxAge: 5).running,
          let snap = try? helper.send(HelperRequest(.snapshot), timeout: 3), snap.ok else {
      lastPipeSample = nil
      return nil
    }
    var bytes: [String: (down: UInt64, up: UInt64)] = [:]
    var out: [[String: Any]] = []
    let prev = lastPipeSample
    for d in snap.devices {
      guard let mac = MACAddress(d.mac), let db = d.downloadBytes, let ub = d.uploadBytes else { continue }
      let id = "mac:\(mac)"
      bytes[id] = (db, ub)
      var downBps = 0, upBps = 0
      if let prev, let last = prev.bytes[id] {
        let dt = now.timeIntervalSince(prev.time)
        // Pipes are recreated on reconfiguration: a smaller counter means "reset", not negative traffic.
        if dt > 0.2 {
          downBps = db >= last.down ? Int(Double(db - last.down) * 8 / dt) : 0
          upBps = ub >= last.up ? Int(Double(ub - last.up) * 8 / dt) : 0
        }
      }
      out.append([
        "deviceId": id, "downloadBps": downBps, "uploadBps": upBps,
        "downloadedBytes": Int(clamping: db), "uploadedBytes": Int(clamping: ub),
      ])
    }
    lastPipeSample = (now, bytes)
    return out
  }

  // MARK: - Global budget and schedules

  private func budgetStatus(report: HelperBudgetReport?) -> [String: Any] {
    let state = (try? PolicyStore.load()) ?? ShaperState()
    let b = state.activeBudget
    let alloc = state.allocatedBudget
    let running = helper.probe(maxAge: 3).running
    var problems = report?.problems ?? []
    if b != nil && !running { problems.insert("The background service is not running, so the budget is not enforced.", at: 0) }
    return [
      "downloadBps": b?.downloadBps ?? 0,
      "uploadBps": b?.uploadBps ?? 0,
      "active": b != nil,
      "enforced": b != nil && running && (report?.enforced ?? false),
      "allocatedDownloadBps": report?.allocatedDownloadBps ?? alloc.down,
      "allocatedUploadBps": report?.allocatedUploadBps ?? alloc.up,
      "coveredClients": report?.coveredClients ?? 0,
      "uncoveredClients": report?.uncoveredClients ?? 0,
      "problems": problems,
    ]
  }

  private func scheduleJSON(_ r: ScheduleRule) -> [String: Any] {
    [
      "id": r.id, "deviceId": "mac:\(r.mac)", "days": r.days,
      "startMinute": r.startMinute, "endMinute": r.endMinute, "action": r.action.rawValue,
      "downloadBps": r.downloadBps, "uploadBps": r.uploadBps, "enabled": r.enabled,
      "active": r.isActive(at: Date()),
    ]
  }

  private func parseSchedule(_ m: [String: Any]) throws -> ScheduleRule {
    let mac = try deviceMAC(m)
    guard let id = m["id"] as? String, let days = m["days"] as? Int,
          let start = m["startMinute"] as? Int, let end = m["endMinute"] as? Int,
          let action = (m["action"] as? String).flatMap(ScheduleAction.init(rawValue:)) else {
      throw BridgeError.invalidArgument("schedule needs id, deviceId, days, startMinute, endMinute and action")
    }
    let rule = ScheduleRule(id: id, mac: mac, days: days, startMinute: start, endMinute: end, action: action,
                            downloadBps: m["downloadBps"] as? Int ?? 0, uploadBps: m["uploadBps"] as? Int ?? 0,
                            enabled: m["enabled"] as? Bool ?? true)
    do { try rule.validate() } catch { throw BridgeError.invalidArgument("\(error)") }
    return rule
  }

  // MARK: - Argument validation (protocol is validated even while the helper is absent)

  private func deviceMAC(_ args: [String: Any]) throws -> MACAddress {
    guard let id = args["deviceId"] as? String, id.hasPrefix("mac:"), let mac = MACAddress(String(id.dropFirst(4))) else {
      throw BridgeError.invalidArgument("deviceId must look like mac:aa:bb:cc:dd:ee:ff")
    }
    return mac
  }

  private func bps(_ args: [String: Any], _ key: String) throws -> Int {
    guard let v = args[key] as? Int, Bandwidth.validate(v) else {
      throw BridgeError.invalidArgument("\(key) must be 0 (unlimited) or \(Bandwidth.minimumBps)–\(Bandwidth.maximumBps) bit/s")
    }
    return v
  }
}

/// Structured errors. Codes are part of protocol v2 and mirrored in Dart.
enum BridgeError: Error {
  case invalidArgument(String)
  case notSharing
  case notFound(String)
  case helperUnavailable(message: String, command: String)
  case helperOutdated(String)
  case applyFailed(String)
  case unknownMethod(String)
  case internalFailure(String)

  var flutterError: FlutterError {
    switch self {
    case .invalidArgument(let m):
      return FlutterError(code: "INVALID_ARGUMENT", message: m, details: nil)
    case .notSharing:
      return FlutterError(code: "SHARING_INACTIVE",
                          message: "macOS Internet Sharing is not active", details: nil)
    case .notFound(let m):
      return FlutterError(code: "NOT_FOUND", message: m, details: nil)
    case .helperUnavailable(let message, let cmd):
      return FlutterError(code: "HELPER_UNAVAILABLE", message: message, details: ["command": cmd])
    case .helperOutdated(let m):
      return FlutterError(code: "HELPER_OUTDATED",
                          message: "The background service is from a different app version. Reinstall it in Settings. \(m)",
                          details: nil)
    case .applyFailed(let m):
      return FlutterError(code: "APPLY_FAILED", message: m, details: nil)
    case .unknownMethod(let m):
      return FlutterError(code: "UNKNOWN_METHOD", message: "Unknown method \(m)", details: nil)
    case .internalFailure(let m):
      return FlutterError(code: "INTERNAL", message: m, details: nil)
    }
  }
}
