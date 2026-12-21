import Foundation
import HotspotCore

// Phase 1 proof-of-concept CLI for NetPilot.
// Read-only commands work as a normal user; anything touching PF/dummynet needs sudo.

let usage = """
hotspotctl — NetPilot command-line tool (shares policies with the app's helper)

Discovery (no root):
  sharing                       Internet Sharing context (upstream, LAN bridge, subnet)
  interfaces                    Interfaces with addresses and 64-bit byte counters
  clients [--all] [--json]      Hotspot clients (MAC identity, IPv4+IPv6, hostname)

Feasibility (sudo):
  probe                         PF / dummynet / anchor / sysctl report (read-only)

Policies (sudo). DEVICE = MAC or current IP. RATE = 5M, 512K, 2.5M, 3000000, unlimited
  limit DEVICE [--down RATE] [--up RATE] [--name NAME]
  unlimit DEVICE                Keep monitoring, remove limits
  block DEVICE | unblock DEVICE
  forget DEVICE                 Remove the device from management entirely
  policies                      Show desired policies, budget and schedules (no root)
  budget [--down RATE] [--up RATE] | budget off
                                Global budget shared by all clients (no args: show)
  schedule add DEVICE --days every|weekdays|weekends|MON,TUE,.. --from HH:MM --to HH:MM
               (--block | [--down RATE] [--up RATE]) [--id ID]
  schedule remove ID | schedule enable ID | schedule disable ID
  apply                         Re-apply all policies (e.g. after reboot)
  refresh                       Update device address tables only (IP changes)
  verify                        Compare kernel state against desired policies
  monitor [--interval SEC]      Live per-device rates (aggregate only without root)
  restore [--forget]            Remove everything this tool created
  hook [--up IFACE] [--down IFACE] [--reset]
                                Phase 1 experiment: choose interfaces the rules attach to

Exit status: 0 ok, 1 error, 2 applied but NOT verified.
"""

var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}
func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
func rate(_ bps: Double) -> String {
    bps >= 1e6 ? String(format: "%7.2f Mbps", bps / 1e6) : String(format: "%7.0f Kbps", bps / 1e3)
}
func bytes(_ b: UInt64) -> String {
    let d = Double(b)
    if d >= 1e9 { return String(format: "%.2f GB", d / 1e9) }
    if d >= 1e6 { return String(format: "%.1f MB", d / 1e6) }
    return String(format: "%.0f KB", d / 1e3)
}

func context() -> SharingContext {
    do { return try SharingContext.detect() } catch { fail("\(error)") }
}
func clients(_ ctx: SharingContext) -> [HotspotClient] {
    do { return try ClientDiscovery.discover(context: ctx) } catch { fail("\(error)") }
}
func resolveDevice(_ arg: String, _ list: [HotspotClient]) -> MACAddress {
    if let mac = MACAddress(arg) { return mac }
    if let ip = IPAddress(arg) {
        if let c = list.first(where: { $0.shapeableAddresses.contains(ip) }) { return c.mac }
        fail("no hotspot client currently holds \(ip)")
    }
    fail("\(arg) is neither a MAC nor an IP address")
}
func parseRate(_ text: String, _ flagName: String) -> Int {
    guard let bps = Bandwidth.parse(text) else {
        fail("bad \(flagName) rate \(text): use e.g. 5M, 512K, unlimited (\(Bandwidth.minimumBps) bit/s minimum)")
    }
    return bps
}
func requireRoot(_ what: String) {
    if !ToolRunner.isRoot { fail("\(what) requires root: run with sudo") }
}

func printVerification(_ results: [DeviceVerification], _ state: ShaperState) -> Int32 {
    var allOK = true
    for v in results {
        let p = state.devices.first { $0.deviceId == v.deviceId }
        let label = p?.name.map { "\($0) " } ?? ""
        print("\(v.verified ? "VERIFIED" : "NOT VERIFIED") \(label)\(v.deviceId) addrs=\(v.addresses.map(\.description).joined(separator: ","))")
        if let p {
            print("    down=\(Bandwidth.format(p.effectiveDownloadBps)) up=\(Bandwidth.format(p.effectiveUploadBps)) blocked=\(p.isBlockedNow)"
                  + (p.schedule.map { " schedule=\($0.ruleIds.joined(separator: ","))" } ?? "")
                  + (p.budgetDownloadBps != nil || p.budgetUploadBps != nil
                     ? " budget-share=\(Bandwidth.format(p.budgetDownloadBps ?? 0))/\(Bandwidth.format(p.budgetUploadBps ?? 0))" : ""))
        }
        for problem in v.problems { print("    - \(problem)") }
        if !v.verified { allOK = false }
    }
    if results.isEmpty { print("(no managed devices)") }
    return allOK ? 0 : 2
}

/// Load state, mutate, apply, verify, save (shared with the helper via PolicyEngine).
func mutateAndApply(_ change: @escaping (inout ShaperState, SharingContext, [HotspotClient]) throws -> Void) -> Never {
    requireRoot("changing policies")
    do {
        let outcome = try PolicyEngine().mutate(change)
        exit(printVerification(outcome.results, outcome.state))
    } catch {
        fail("\(error)")
    }
}

func printBudget(_ state: ShaperState) {
    guard let b = state.activeBudget else { print("global budget: none"); return }
    let a = state.allocatedBudget
    print("global budget: down=\(Bandwidth.format(b.downloadBps)) up=\(Bandwidth.format(b.uploadBps)) "
          + "(handed out \(Bandwidth.format(a.down))/\(Bandwidth.format(a.up)) across \(state.devices.filter { !$0.isBlockedNow }.count) devices)")
}

let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

func printSchedules(_ state: ShaperState) {
    let rules = state.schedules ?? []
    if rules.isEmpty { print("schedules: none"); return }
    print("schedules:")
    for r in rules {
        let days = (0..<7).filter { r.days & (1 << $0) != 0 }.map { dayNames[$0] }.joined(separator: ",")
        let what = r.action == .block ? "block" : "down=\(Bandwidth.format(r.downloadBps)) up=\(Bandwidth.format(r.uploadBps))"
        print("  \(r.id) \(r.mac) \(days) \(clock(r.startMinute))-\(clock(r.endMinute)) \(what)\(r.enabled ? "" : " (disabled)")\(r.isActive(at: Date()) ? " ACTIVE" : "")")
    }
}

func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }

func parseClock(_ s: String) -> Int? {
    let p = s.split(separator: ":").compactMap { Int($0) }
    guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
    return p[0] * 60 + p[1]
}

func parseDays(_ s: String) -> Int? {
    switch s.lowercased() {
    case "every", "everyday", "all": return ScheduleRule.everyDay
    case "weekdays": return ScheduleRule.weekdays
    case "weekends": return ScheduleRule.weekends
    default:
        var mask = 0
        for part in s.lowercased().split(separator: ",") {
            guard let i = dayNames.firstIndex(of: String(part.prefix(3))) else { return nil }
            mask |= 1 << i
        }
        return mask == 0 ? nil : mask
    }
}

guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()

switch command {
case "sharing":
    let c = context()
    print("""
    Internet Sharing : \(c.natEnabled ? "enabled" : "NAT flag off")
    Upstream         : \(c.upstreamInterface ?? "?")
    Shared to        : \(c.sharingDevices.joined(separator: ", "))
    LAN interface    : \(c.lanInterface)
    Subnet / gateway : \(c.subnet) via \(c.gateway)
    DHCP range       : \(c.dhcpRange.map { "\($0.0) - \($0.1)" } ?? "?")
    """)

case "interfaces":
    for i in try NetworkInterfaces.list() where i.isUp {
        let addrs = (i.ipv4 + i.ipv6.filter { !$0.isIPv6LinkLocal }).map(\.description).joined(separator: " ")
        print("\(pad(i.name, 10)) \(pad(i.mac?.description ?? "-", 18)) in=\(pad(bytes(i.bytesIn), 10)) out=\(pad(bytes(i.bytesOut), 10)) \(addrs)")
    }

case "clients":
    let all = flag("--all"), json = flag("--json")
    let ctx = context()
    let list = clients(ctx).filter { all || $0.isConnected || !$0.shapeableAddresses.isEmpty }
    if json {
        let objs: [[String: Any]] = list.map { c in
            ["id": c.deviceId, "macAddress": c.mac.description, "hostname": c.hostname ?? NSNull(),
             "ipv4": c.ipv4.map(\.description), "ipv6": c.ipv6.map(\.description),
             "isConnected": c.isConnected, "randomizedMac": c.hasRandomizedMAC]
        }
        let data = try JSONSerialization.data(withJSONObject: objs, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    } else {
        print("\(pad("STATE", 9)) \(pad("MAC", 18)) \(pad("HOSTNAME", 26)) ADDRESSES")
        for c in list {
            let addrs = c.shapeableAddresses.map(\.description).joined(separator: " ")
            print("\(pad(c.isConnected ? "online" : "offline", 9)) \(pad(c.mac.description + (c.hasRandomizedMAC ? "*" : ""), 18)) \(pad(c.hostname ?? "-", 26)) \(addrs)")
        }
        print("\n* randomized (private) MAC: identity may change if the client rotates it")
    }

case "probe":
    let ctx = try? SharingContext.detect()
    print("== Internet Sharing")
    print(ctx.map { "LAN \($0.lanInterface) \($0.subnet), upstream \($0.upstreamInterface ?? "?")" } ?? "NOT ACTIVE")
    print("\n== sysctl")
    for name in ["net.inet.ip.forwarding", "net.inet6.ip6.forwarding",
                 "net.link.bridge.output_skip_filters", "net.link.bridge.enable_early_input"] {
        print("\(name) = \(SysctlValue.int(name).map(String.init) ?? "n/a")")
    }
    print("\n== binaries")
    for t in [SystemTool.pfctl, .dnctl] {
        print("\(t.rawValue): \(FileManager.default.isExecutableFile(atPath: t.rawValue) ? "present" : "MISSING")")
    }
    requireRoot("the PF/dummynet part of probe")
    let sections: [(String, SystemTool, [String])] = [
        ("pf status", .pfctl, ["-s", "info"]),
        ("pf enable references", .pfctl, ["-s", "References"]),
        ("anchors (recursive)", .pfctl, ["-v", "-s", "Anchors"]),
        ("our anchor", .pfctl, ["-a", ShaperLayout.anchor, "-s", "all"]),
        ("dummynet pipes", .dnctl, ["pipe", "show"]),
    ]
    for (title, tool, a) in sections {
        print("\n== \(title): \(tool.rawValue) \(a.joined(separator: " "))")
        let r = try ToolRunner.run(tool, a, check: false)
        print(r.combined.trimmingCharacters(in: .whitespacesAndNewlines))
        if r.status != 0 { print("(exit \(r.status))") }
    }

case "limit":
    guard let dev = args.first else { fail("limit needs a DEVICE") }
    let down = option("--down").map { parseRate($0, "--down") }
    let up = option("--up").map { parseRate($0, "--up") }
    let name = option("--name")
    if down == nil && up == nil && name == nil { fail("give --down and/or --up") }
    mutateAndApply { state, _, list in
        let mac = resolveDevice(dev, list)
        try state.upsert(mac) { p in
            if let down { p.downloadBps = down }
            if let up { p.uploadBps = up }
            if let name { p.name = name }
            p.limitEnabled = true
        }
    }

case "unlimit", "block", "unblock", "forget":
    guard let dev = args.first else { fail("\(command) needs a DEVICE") }
    mutateAndApply { state, _, list in
        let mac = resolveDevice(dev, list)
        switch command {
        case "unlimit": try state.upsert(mac) { $0.limitEnabled = false }
        case "block": try state.upsert(mac) { $0.blocked = true }
        case "unblock": try state.upsert(mac) { $0.blocked = false }
        default:
            guard state.policy(for: mac) != nil else { throw CoreError.notFound("\(mac) is not managed") }
            state.remove(mac)
        }
    }

case "hook":
    let up = option("--up"), down = option("--down"), reset = flag("--reset")
    mutateAndApply { state, _, _ in
        if reset { state.uploadInterface = nil; state.downloadInterface = nil }
        if let up { state.uploadInterface = up }
        if let down { state.downloadInterface = down }
    }

case "apply":
    mutateAndApply { _, _, _ in }

case "refresh":
    requireRoot("refresh")
    let ctx = context()
    try PolicyEngine().refreshAddresses(clients: clients(ctx))
    let (state, results) = try PolicyEngine().verify()
    exit(printVerification(results, state))

case "verify":
    requireRoot("verify")
    let (state, results) = try PolicyEngine().verify()
    exit(printVerification(results, state))

case "policies":
    let state = try PolicyStore.load()
    print("store: \(PolicyStore.path)")
    print("pf token: \(state.pfToken ?? "none")   hooks: up=\(state.uploadInterface ?? "<lan>") down=\(state.downloadInterface ?? "<lan>")")
    for p in state.devices.sorted(by: { $0.slot < $1.slot }) {
        print("slot \(p.slot) \(p.deviceId) \(p.name ?? "")\(p.auto == true ? " (budget only)" : "") limits=\(p.limitEnabled ? "on" : "off") down=\(Bandwidth.format(p.downloadBps)) up=\(Bandwidth.format(p.uploadBps)) blocked=\(p.blocked) pipes=\(ShaperLayout.uploadPipe(p.slot))/\(ShaperLayout.downloadPipe(p.slot))")
        if let e = p.schedule { print("    schedule active (\(e.ruleIds.joined(separator: ","))): \(e.blocked ? "BLOCKED" : "down=\(Bandwidth.format(e.downloadBps)) up=\(Bandwidth.format(e.uploadBps))")") }
        if p.budgetDownloadBps != nil || p.budgetUploadBps != nil {
            print("    budget share: down=\(Bandwidth.format(p.budgetDownloadBps ?? 0)) up=\(Bandwidth.format(p.budgetUploadBps ?? 0)) -> pipes \(Bandwidth.format(p.effectiveDownloadBps))/\(Bandwidth.format(p.effectiveUploadBps))")
        }
    }
    printBudget(state)
    printSchedules(state)

case "budget":
    if args.first == "off" {
        mutateAndApply { state, _, _ in state.budget = nil }
    }
    let down = option("--down").map { parseRate($0, "--down") }
    let up = option("--up").map { parseRate($0, "--up") }
    if down == nil && up == nil {
        printBudget(try PolicyStore.load())
        exit(0)
    }
    mutateAndApply { state, _, _ in
        let b = GlobalBudget(downloadBps: down ?? state.budget?.downloadBps ?? 0, uploadBps: up ?? state.budget?.uploadBps ?? 0)
        try b.validate()
        state.budget = b.isActive ? b : nil
    }

case "schedule":
    guard let sub = args.first else { fail("schedule needs add, remove, enable or disable") }
    args.removeFirst()
    switch sub {
    case "add":
        guard let dev = args.first else { fail("schedule add needs a DEVICE") }
        let block = flag("--block")
        let down = option("--down").map { parseRate($0, "--down") } ?? 0
        let up = option("--up").map { parseRate($0, "--up") } ?? 0
        guard let from = option("--from").flatMap(parseClock), let to = option("--to").flatMap(parseClock) else {
            fail("give --from HH:MM and --to HH:MM")
        }
        guard let days = parseDays(option("--days") ?? "every") else { fail("bad --days") }
        let id = option("--id") ?? "cli-\(Int(Date().timeIntervalSince1970))"
        mutateAndApply { state, _, list in
            let rule = ScheduleRule(id: id, mac: resolveDevice(dev, list), days: days, startMinute: from, endMinute: to,
                                    action: block ? .block : .limit, downloadBps: down, uploadBps: up)
            try rule.validate()
            var rules = (state.schedules ?? []).filter { $0.id != id }
            rules.append(rule)
            state.schedules = rules
        }
    case "remove", "enable", "disable":
        guard let id = args.first else { fail("schedule \(sub) needs an ID") }
        mutateAndApply { state, _, _ in
            var rules = state.schedules ?? []
            guard let i = rules.firstIndex(where: { $0.id == id }) else { throw CoreError.notFound("no schedule \(id)") }
            if sub == "remove" { rules.remove(at: i) } else { rules[i].enabled = sub == "enable" }
            state.schedules = rules.isEmpty ? nil : rules
        }
    default:
        fail("unknown schedule command \(sub)")
    }

case "monitor":
    let interval = Double(option("--interval") ?? "2") ?? 2
    let ctx = context()
    let state = (try? PolicyStore.load()) ?? ShaperState()
    let names = Dictionary(uniqueKeysWithValues: clients(ctx).map { ($0.mac, $0.hostname ?? "-") })
    if !ToolRunner.isRoot { print("(not root: showing aggregate hotspot traffic only)") }

    func sample() -> (Date, (UInt64, UInt64)?, [Int: PipeCounters]) {
        let lanIndex = (try? NetworkInterfaces.list())?.first { $0.name == ctx.lanInterface }?.index
        let agg = lanIndex.flatMap { try? NetworkInterfaces.interfaceCounters()[$0] }
        let pipes = ToolRunner.isRoot ? ((try? PFDummynetShaper.listPipes()) ?? [:]) : [:]
        return (Date(), agg, pipes)
    }
    func delta(_ a: UInt64, _ b: UInt64) -> UInt64 { b >= a ? b - a : b } // counter reset -> count from 0

    var prev = sample()
    while true {
        Thread.sleep(forTimeInterval: interval)
        let cur = sample()
        let dt = cur.0.timeIntervalSince(prev.0)
        print("\u{1B}[2J\u{1B}[H" + "Hotspot \(ctx.lanInterface)  \(DateFormatter.localizedString(from: cur.0, dateStyle: .none, timeStyle: .medium))")
        if let a = prev.1, let b = cur.1 {
            // The bridge's "out" is traffic towards clients = their download.
            print("TOTAL  download \(rate(Double(delta(a.1, b.1)) * 8 / dt))   upload \(rate(Double(delta(a.0, b.0)) * 8 / dt))")
        }
        if ToolRunner.isRoot {
            print("\n\(pad("DEVICE", 28)) \(pad("DOWNLOAD", 13)) \(pad("UP", 13)) \(pad("LIMIT d/u", 26)) TOTAL d/u   DROPS")
            for p in state.devices.sorted(by: { $0.slot < $1.slot }) {
                let u = ShaperLayout.uploadPipe(p.slot), d = ShaperLayout.downloadPipe(p.slot)
                guard let cu = cur.2[u], let cd = cur.2[d] else { print("\(p.deviceId): pipes missing — run apply"); continue }
                let pu = prev.2[u] ?? cu, pd = prev.2[d] ?? cd
                let label = p.name ?? names[p.mac] ?? p.mac.description
                let limit = p.blocked ? "BLOCKED" : "\(Bandwidth.format(p.effectiveDownloadBps))/\(Bandwidth.format(p.effectiveUploadBps))"
                print("\(pad(String(label.prefix(27)), 28)) \(pad(rate(Double(delta(pd.bytes, cd.bytes)) * 8 / dt), 13)) \(pad(rate(Double(delta(pu.bytes, cu.bytes)) * 8 / dt), 13)) \(pad(limit, 26)) \(bytes(cd.bytes))/\(bytes(cu.bytes))  \(cd.drops)/\(cu.drops)")
            }
        }
        prev = cur
    }

case "restore":
    requireRoot("restore")
    let forget = flag("--forget")
    do {
        try PolicyEngine().restore(forget: forget)
        print("Removed anchor \(ShaperLayout.anchor), its tables, pipes \(ShaperLayout.pipeRange), and our pf reference.")
        print(forget ? "Policies forgotten." : "Policies kept in \(PolicyStore.path); `apply` re-installs them.")
        if !forget { print("Note: if the background helper is installed it re-applies kept policies within seconds. Use --forget, or the app's Restore defaults.") }
    } catch {
        fail("\(error)")
    }

case "-h", "--help", "help":
    print(usage)

default:
    fail("unknown command \(command)\n\n\(usage)")
}
