import Foundation
import HotspotCore
import os

/// All enforcement work of the privileged helper, serialised on one queue.
///
/// Besides answering the app, a background loop keeps the kernel converged with the
/// stored policies while the app is closed:
///   - after boot / helper start: full apply (PF and dummynet state do not survive reboot)
///   - Internet Sharing restarted or re-addressed: full apply (rules name the LAN interface)
///   - client IPs changed: rewrite address tables only
///   - rules or pipes disappeared (someone flushed PF): re-apply, at most once a minute
///   - a schedule started or ended, or a client joined/left while a global budget is set: re-apply
///   - global budget set: re-split it between devices from measured pipe rates (pipes only)
final class HelperService {
    static let log = Logger(subsystem: "com.machotspotmanager.helper", category: "service")
    static let version = "0.7.1"

    private let queue = DispatchQueue(label: "com.machotspotmanager.helper.work")
    private let engine = PolicyEngine()
    private let startedAt = Date()
    private let history = HistoryCollector()
    private var timer: DispatchSourceTimer?

    // Loop state (queue only).
    private var appliedContextKey: String?
    private var appliedAddresses: [MACAddress: [IPAddress]] = [:]
    private var verification: [String: DeviceVerification] = [:]
    private var verifiedAt: Date?
    private var lastVerify = Date.distantPast
    private var lastHeal = Date.distantPast
    private var lastApplyFailure = Date.distantPast
    private var lastError: String?
    /// Previous pipe byte counters, for the budget's rate measurement.
    private var rateSample: (time: Date, bytes: [Int: UInt64])?
    private var budgetReport: HelperBudgetReport?

    static let tickInterval: DispatchTimeInterval = .seconds(3)
    static let verifyInterval: TimeInterval = 15
    static let healInterval: TimeInterval = 60
    static let retryAfterFailure: TimeInterval = 30

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: Self.tickInterval, leeway: .milliseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    /// Called on SIGTERM: write the last minute of history before exiting.
    func shutdown() {
        queue.sync { history.flush() }
    }

    func handle(_ data: Data, reply: @escaping (Data) -> Void) {
        queue.async {
            let response: HelperResponse
            if data.count > HelperIdentity.maxRequestBytes {
                response = .failure(.invalidArgument, "request too large")
            } else if let req = try? HelperCoding.decoder().decode(HelperRequest.self, from: data) {
                response = self.execute(req)
            } else {
                response = .failure(.invalidArgument, "malformed request")
            }
            reply((try? HelperCoding.encoder().encode(response)) ?? Data())
        }
    }

    // MARK: - Commands

    private func execute(_ req: HelperRequest) -> HelperResponse {
        guard req.protocolVersion == HelperIdentity.protocolVersion else {
            return .failure(.unsupportedProtocol,
                            "helper speaks protocol \(HelperIdentity.protocolVersion), app sent \(req.protocolVersion): reinstall the helper")
        }
        do {
            switch req.command {
            case .hello:
                return base()
            case .snapshot:
                return snapshot()
            case .reapply:
                return try mutate("reapply") { _ in }
            case .configureHistory:
                guard let days = req.retentionDays, HistoryStore.retentionRange.contains(days) else {
                    return .failure(.invalidArgument, "retentionDays must be \(HistoryStore.retentionRange.lowerBound)–\(HistoryStore.retentionRange.upperBound)")
                }
                try history.setRetention(days)
                return base()
            case .clearHistory:
                try history.clear()
                return base()
            case .setBudget:
                let budget = GlobalBudget(downloadBps: req.downloadBps ?? -1, uploadBps: req.uploadBps ?? -1)
                try budget.validate()
                rateSample = nil
                return try mutate("setBudget") { $0.budget = budget.isActive ? budget : nil }
            case .setSchedules:
                let rules = req.schedules ?? []
                guard rules.count <= ScheduleRule.maxRules else {
                    return .failure(.invalidArgument, "at most \(ScheduleRule.maxRules) schedules")
                }
                guard Set(rules.map(\.id)).count == rules.count else {
                    return .failure(.invalidArgument, "schedule ids must be unique")
                }
                try rules.forEach { try $0.validate() }
                return try mutate("setSchedules") { $0.schedules = rules.isEmpty ? nil : rules }
            case .restore:
                try engine.restore(forget: true)
                resetLoopState()
                Self.log.notice("restore requested by app")
                return snapshot()
            case .setLimit, .removeLimit, .block, .unblock, .forget:
                guard let text = req.mac, let mac = MACAddress(text), !mac.isMulticast else {
                    return .failure(.invalidArgument, "mac must be a unicast MAC address")
                }
                return try mutate(req.command.rawValue) { state in
                    switch req.command {
                    case .setLimit:
                        let down = req.downloadBps ?? -1, up = req.uploadBps ?? -1
                        guard Bandwidth.validate(down), Bandwidth.validate(up) else {
                            throw CoreError.invalidArgument(
                                "limits must be 0 (unlimited) or \(Bandwidth.minimumBps)–\(Bandwidth.maximumBps) bit/s")
                        }
                        try state.upsert(mac) {
                            $0.downloadBps = down
                            $0.uploadBps = up
                            $0.limitEnabled = down > 0 || up > 0
                        }
                    case .removeLimit:
                        try state.upsert(mac) { $0.limitEnabled = false }
                    case .block:
                        try state.upsert(mac) { $0.blocked = true }
                    case .unblock:
                        try state.upsert(mac) { $0.blocked = false }
                    default:
                        guard state.policy(for: mac) != nil else { throw CoreError.notFound("\(mac) is not managed") }
                        state.remove(mac)
                    }
                }
            }
        } catch let e as CoreError {
            return .failure(Self.code(for: e), e.description)
        } catch {
            return .failure(.failed, "\(error)")
        }
    }

    private func mutate(_ what: String, _ change: (inout ShaperState) throws -> Void) throws -> HelperResponse {
        let outcome = try engine.mutate { state, _, _ in try change(&state) }
        record(outcome)
        updateBudgetReport(state: outcome.state, clients: outcome.clients)
        let failed = outcome.results.filter { !$0.verified }.count
        Self.log.notice("\(what, privacy: .public): \(outcome.state.devices.count, privacy: .public) policies applied, \(failed, privacy: .public) not verified")
        return snapshot()
    }

    private func base() -> HelperResponse {
        var r = HelperResponse(ok: true)
        r.helperVersion = Self.version
        r.pid = getpid()
        r.startedAt = startedAt
        r.verifiedAt = verifiedAt
        r.lastError = lastError
        r.historyRetentionDays = history.retentionDays()
        r.historyError = history.lastError
        r.budget = budgetReport
        return r
    }

    /// Cached verification (refreshed by the loop and after every change) plus fresh counters.
    private func snapshot() -> HelperResponse {
        var r = base()
        let state = (try? PolicyStore.load()) ?? ShaperState()
        let pipes = (try? PFDummynetShaper.listPipes()) ?? [:]
        r.devices = state.devices.sorted { $0.slot < $1.slot }.map { p in
            let v = verification[p.deviceId]
            let up = pipes[ShaperLayout.uploadPipe(p.slot)], down = pipes[ShaperLayout.downloadPipe(p.slot)]
            var report = HelperDeviceReport(
                mac: p.mac.description, limitEnabled: p.limitEnabled, blocked: p.blocked,
                downloadBps: p.downloadBps, uploadBps: p.uploadBps,
                verified: v?.verified ?? false,
                problems: v?.problems ?? ["not verified yet"],
                addresses: v?.addresses.map(\.description) ?? [],
                downloadBytes: down?.bytes, uploadBytes: up?.bytes,
                downloadDrops: down?.drops, uploadDrops: up?.drops)
            report.schedule = p.schedule
            report.budgetDownloadBps = p.budgetDownloadBps
            report.budgetUploadBps = p.budgetUploadBps
            report.effectiveDownloadBps = p.effectiveDownloadBps
            report.effectiveUploadBps = p.effectiveUploadBps
            report.auto = p.auto
            return report
        }
        return r
    }

    // MARK: - Background loop

    private func tick() {
        let ctx = try? SharingContext.detect()
        let stored = try? PolicyStore.load()
        // History first: it must keep recording whatever happens to enforcement below.
        history.sample(context: ctx, state: stored ?? ShaperState())
        history.flushIfDue { ctx.flatMap { try? ClientDiscovery.discover(context: $0) } ?? [] }
        do {
            guard let ctx else {
                // Sharing off: the bridge is gone, rules match nothing. Re-apply when it returns.
                appliedContextKey = nil
                rateSample = nil
                budgetReport = stored?.activeBudget.map {
                    Self.report($0, stored!, covered: 0, uncovered: 0, problems: ["Internet Sharing is off"])
                }
                return
            }
            var state = try PolicyStore.load()
            if appliedContextKey != Self.key(ctx), !state.devices.isEmpty || state.activeBudget != nil {
                // A failing apply (e.g. pfctl error) is retried every 30 s, not every tick.
                guard Date().timeIntervalSince(lastApplyFailure) >= Self.retryAfterFailure else { return }
                Self.log.notice("sharing context changed or helper started: applying \(state.devices.count, privacy: .public) policies")
                let o = try engine.mutate { _, _, _ in }
                record(o)
                updateBudgetReport(state: o.state, clients: o.clients)
                return
            }
            let clients = try ClientDiscovery.discover(context: ctx)
            // A schedule started or ended, or a client joined or left while a budget is set.
            if try engine.needsSync(context: ctx, clients: clients) {
                Self.log.notice("schedules or budget members changed: re-applying")
                let o = try engine.mutate { _, _, _ in }
                record(o)
                updateBudgetReport(state: o.state, clients: o.clients)
                return
            }
            guard !state.devices.isEmpty else {
                appliedContextKey = Self.key(ctx)
                verification = [:]
                budgetReport = state.activeBudget.map { Self.report($0, state, covered: 0, uncovered: 0, problems: []) }
                return
            }
            let addresses = PFDummynetShaper.resolveAddresses(state: state, clients: clients)
            var changed = false
            if addresses != appliedAddresses {
                try engine.refreshAddresses(clients: clients)
                appliedAddresses = addresses
                changed = true
            }
            if state.activeBudget != nil, let rates = measureRates(state), let new = try engine.rebalanceBudget(rates: rates) {
                state = new
                changed = true
            }
            if changed || Date().timeIntervalSince(lastVerify) >= Self.verifyInterval {
                let results = try engine.shaper.verify(state: state, context: ctx, clients: clients)
                storeVerification(results)
                let broken = results.contains { !($0.rulesOK && $0.uploadPipeOK && $0.downloadPipeOK) }
                if broken && Date().timeIntervalSince(lastHeal) >= Self.healInterval {
                    lastHeal = Date()
                    Self.log.error("kernel state drifted from stored policies: re-applying")
                    record(try engine.mutate { _, _, _ in })
                }
            }
            updateBudgetReport(state: state, clients: clients)
            lastError = nil
        } catch {
            lastError = "\(error)"
            lastApplyFailure = Date()
            Self.log.error("background loop: \(String(describing: error), privacy: .public)")
        }
    }

    /// Per-device throughput since the previous tick, from the dummynet pipe counters.
    private func measureRates(_ state: ShaperState) -> [MACAddress: (down: Int, up: Int)]? {
        guard let pipes = try? PFDummynetShaper.listPipes() else { return nil }
        let now = Date()
        defer { rateSample = (now, pipes.mapValues(\.bytes)) }
        guard let prev = rateSample else { return nil }
        let dt = now.timeIntervalSince(prev.time)
        guard dt > 0.5 else { return nil }
        func rate(_ pipe: Int) -> Int {
            guard let cur = pipes[pipe]?.bytes else { return 0 }
            let last = prev.bytes[pipe] ?? cur
            return Int(Double(cur >= last ? cur - last : cur) * 8 / dt) // smaller = pipe recreated
        }
        var out: [MACAddress: (down: Int, up: Int)] = [:]
        for p in state.devices {
            out[p.mac] = (rate(ShaperLayout.downloadPipe(p.slot)), rate(ShaperLayout.uploadPipe(p.slot)))
        }
        return out
    }

    private func updateBudgetReport(state: ShaperState, clients: [HotspotClient]) {
        guard let budget = state.activeBudget else { budgetReport = nil; return }
        let present = clients.filter { $0.isConnected || ($0.lease?.isActive ?? false) }
        let managed = Set(state.devices.map(\.mac))
        let uncovered = present.filter { !managed.contains($0.mac) }.count
        var problems: [String] = []
        if uncovered > 0 { problems.append("\(uncovered) new client(s) not covered yet (added within seconds)") }
        let alloc = state.allocatedBudget
        if budget.downloadBps > 0 && alloc.down > budget.downloadBps + Bandwidth.minimumBps * state.devices.count {
            problems.append("download shares exceed the budget")
        }
        if budget.uploadBps > 0 && alloc.up > budget.uploadBps + Bandwidth.minimumBps * state.devices.count {
            problems.append("upload shares exceed the budget")
        }
        for p in state.devices where !p.isBlockedNow {
            guard let v = verification[p.deviceId] else {
                problems.append("\(p.name ?? p.mac.description): pipes not verified yet")
                continue
            }
            if !(v.uploadPipeOK && v.downloadPipeOK && v.rulesOK) {
                problems.append("\(p.name ?? p.mac.description): \(v.problems.first ?? "pipes do not match")")
            }
        }
        budgetReport = Self.report(budget, state, covered: present.count - uncovered, uncovered: uncovered, problems: problems)
    }

    private static func report(_ b: GlobalBudget, _ state: ShaperState, covered: Int, uncovered: Int,
                               problems: [String]) -> HelperBudgetReport {
        let alloc = state.allocatedBudget
        return HelperBudgetReport(downloadBps: b.downloadBps, uploadBps: b.uploadBps,
                                  allocatedDownloadBps: alloc.down, allocatedUploadBps: alloc.up,
                                  coveredClients: covered, uncoveredClients: uncovered,
                                  enforced: problems.isEmpty, problems: problems)
    }

    private func record(_ o: PolicyEngine.Outcome) {
        appliedContextKey = Self.key(o.context)
        appliedAddresses = PFDummynetShaper.resolveAddresses(state: o.state, clients: o.clients)
        storeVerification(o.results)
        lastError = nil
    }

    private func storeVerification(_ results: [DeviceVerification]) {
        verification = Dictionary(results.map { ($0.deviceId, $0) }, uniquingKeysWith: { a, _ in a })
        verifiedAt = Date()
        lastVerify = Date()
    }

    private func resetLoopState() {
        rateSample = nil
        budgetReport = nil
        appliedContextKey = nil
        appliedAddresses = [:]
        verification = [:]
    }

    private static func key(_ c: SharingContext) -> String {
        "\(c.lanInterface)|\(c.subnet)|\(c.lanIPv6.map(\.description).sorted().joined(separator: ","))"
    }

    private static func code(for e: CoreError) -> HelperErrorCode {
        switch e {
        case .invalidArgument: return .invalidArgument
        case .sharingNotActive: return .sharingInactive
        case .notFound: return .notFound
        default: return .failed
        }
    }
}
