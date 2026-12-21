import Darwin
import Foundation
import os

/// The single code path that changes enforcement: load desired state, mutate it,
/// converge the kernel, verify, save. Shared by `hotspotctl` and the privileged
/// helper so both behave identically; a cross-process lock stops them racing.
public struct PolicyEngine {
    static let log = Logger(subsystem: "com.machotspotmanager.core", category: "engine")

    public let shaper = PFDummynetShaper()

    public init() {}

    public struct Outcome {
        public var state: ShaperState
        public var context: SharingContext
        public var clients: [HotspotClient]
        public var results: [DeviceVerification]
    }

    /// Exclusive advisory lock on the policy store, held across load -> apply -> save.
    public static func withLock<T>(_ body: () throws -> T) throws -> T {
        guard ToolRunner.isRoot else { throw CoreError.requiresRoot("changing policies") }
        try FileManager.default.createDirectory(atPath: PolicyStore.directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        let fd = open(PolicyStore.directory + "/.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CoreError.io("cannot open policy lock: \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw CoreError.io("cannot lock policy store: \(String(cString: strerror(errno)))") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    /// Load, mutate, apply, save. The state is saved even when verification fails,
    /// because it is the *desired* state; the returned results report the gap.
    public func mutate(_ change: (inout ShaperState, SharingContext, [HotspotClient]) throws -> Void) throws -> Outcome {
        try Self.withLock {
            let ctx = try SharingContext.detect()
            let clients = try ClientDiscovery.discover(context: ctx)
            var state = try PolicyStore.load()
            let wasBlocked = Set(state.devices.filter(\.isBlockedNow).map(\.mac))
            try change(&state, ctx, clients)
            // Schedules, budget members and shares follow every change.
            try state.sync(now: Date(), clients: clients)
            let results = try shaper.apply(state: &state, context: ctx, clients: clients, previouslyBlocked: wasBlocked)
            try PolicyStore.save(state)
            return Outcome(state: state, context: ctx, clients: clients, results: results)
        }
    }

    /// True when the clock or the clients present mean the stored state is out of date
    /// (a schedule started or ended, a client joined or left while a budget is set).
    public func needsSync(context: SharingContext, clients: [HotspotClient], now: Date = Date()) throws -> Bool {
        var state = try PolicyStore.load()
        return try state.sync(now: now, clients: clients)
    }

    /// Re-split the global budget from measured rates and re-configure only the pipes
    /// whose bandwidth changed. Returns the new state, or nil when nothing changed.
    public func rebalanceBudget(rates: [MACAddress: (down: Int, up: Int)]) throws -> ShaperState? {
        try Self.withLock {
            let old = try PolicyStore.load()
            var state = old
            guard state.rebalanceBudget(rates: rates) else { return nil }
            try shaper.reconfigurePipes(from: old, to: state)
            try PolicyStore.save(state)
            return state
        }
    }

    /// Rewrite address tables only (DHCP renewals, new IPv6 privacy addresses).
    public func refreshAddresses(clients: [HotspotClient]) throws {
        try Self.withLock {
            try shaper.refreshAddresses(state: try PolicyStore.load(), clients: clients)
        }
    }

    /// Remove every kernel object we own. `forget` also clears the stored policies.
    public func restore(forget: Bool) throws {
        try Self.withLock {
            var state = (try? PolicyStore.load()) ?? ShaperState()
            var failure: Error?
            do { try shaper.restore(state: &state) } catch { failure = error }
            if forget { state.devices = [] }
            try PolicyStore.save(state)
            Self.log.notice("restore (forget=\(forget, privacy: .public)) done")
            if let failure { throw failure }
        }
    }

    public func verify() throws -> (ShaperState, [DeviceVerification]) {
        let ctx = try SharingContext.detect()
        let state = try PolicyStore.load()
        return (state, try shaper.verify(state: state, context: ctx, clients: try ClientDiscovery.discover(context: ctx)))
    }
}
