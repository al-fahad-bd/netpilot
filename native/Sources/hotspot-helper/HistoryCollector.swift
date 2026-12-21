import Foundation
import HotspotCore
import os

/// Records traffic history (Phase 6). Called from the helper's work queue only.
///
/// Every loop tick (3 s) it samples:
///   - the LAN bridge's 64-bit counters -> the whole hotspot ("*")
///   - each managed device's dummynet pipes -> that device ("mac:...")
/// Deltas accumulate in memory per 15-minute bucket and are written once a minute
/// (and on shutdown), so the database sees one small transaction per minute.
/// Unmanaged devices have no pipes; the app derives them as total minus managed.
final class HistoryCollector {
    static let log = Logger(subsystem: "com.machotspotmanager.helper", category: "history")
    static let flushInterval: TimeInterval = 60
    static let pruneInterval: TimeInterval = 6 * 3600
    static let maxPendingRows = 50_000

    private var store: HistoryStore?
    private var counters = CounterDeltas()
    private var pending: [String: UsageRow] = [:]
    private var lastFlush = Date()
    private var lastPrune = Date.distantPast
    private(set) var lastError: String?

    func sample(context ctx: SharingContext?, state: ShaperState) {
        guard let ctx else {
            counters.retain([]) // bridge gone: next one starts a fresh baseline
            return
        }
        let bucket = HistoryStore.bucket(for: Date())
        var live = Set<String>()

        if let iface = (try? NetworkInterfaces.list())?.first(where: { $0.name == ctx.lanInterface }),
           let c = (try? NetworkInterfaces.interfaceCounters())?[iface.index] {
            // Bridge "out" = towards clients = download.
            let key = "if:\(iface.name):\(iface.index)"
            live.formUnion([key + ":out", key + ":in"])
            add(bucket, HistoryStore.totalDevice,
                down: counters.delta(key + ":out", c.1), up: counters.delta(key + ":in", c.0))
        }

        if !state.devices.isEmpty, let pipes = try? PFDummynetShaper.listPipes() {
            for p in state.devices {
                let dn = ShaperLayout.downloadPipe(p.slot), un = ShaperLayout.uploadPipe(p.slot)
                guard let d = pipes[dn], let u = pipes[un] else { continue }
                // The MAC is part of the key so a reused slot starts a new baseline.
                let dk = "pipe:\(dn):\(p.mac)", uk = "pipe:\(un):\(p.mac)"
                live.formUnion([dk, uk])
                add(bucket, p.deviceId, down: counters.delta(dk, d.bytes), up: counters.delta(uk, u.bytes))
            }
        }
        counters.retain(live)
    }

    private func add(_ bucket: Int64, _ device: String, down: UInt64, up: UInt64) {
        guard down + up > 0 else { return }
        let k = "\(bucket)|\(device)"
        var row = pending[k] ?? UsageRow(bucket: bucket, device: device, down: 0, up: 0)
        row.down += down
        row.up += up
        pending[k] = row
    }

    /// Writes pending rows when due. `clients` is evaluated only when writing.
    func flushIfDue(clients: () -> [HotspotClient]) {
        guard Date().timeIntervalSince(lastFlush) >= Self.flushInterval else { return }
        flush(clients: clients())
    }

    func flush(clients: [HotspotClient] = []) {
        lastFlush = Date()
        do {
            let store = try open()
            try store.record(Array(pending.values))
            pending.removeAll()
            try store.noteSeen(clients.filter(\.isConnected).map { (id: $0.deviceId, hostname: $0.hostname) }, at: Date())
            if Date().timeIntervalSince(lastPrune) >= Self.pruneInterval {
                try prune(store)
            }
            lastError = nil
        } catch {
            lastError = "\(error)"
            Self.log.error("history write failed: \(String(describing: error), privacy: .public)")
            if pending.count > Self.maxPendingRows { pending.removeAll() } // never grow without bound
            store = nil // reopen next time (file may have been removed)
        }
    }

    func retentionDays() -> Int? { try? open().retentionDays() }

    func setRetention(_ days: Int) throws {
        let store = try open()
        try store.setRetentionDays(days)
        try prune(store)
        Self.log.notice("history retention set to \(days, privacy: .public) days")
    }

    func clear() throws {
        pending.removeAll()
        try open().clear()
        Self.log.notice("history cleared")
    }

    private func prune(_ store: HistoryStore) throws {
        let days = try store.retentionDays()
        try store.prune(before: Date().addingTimeInterval(-Double(days) * 86_400))
        lastPrune = Date()
    }

    private func open() throws -> HistoryStore {
        if let store { return store }
        try FileManager.default.createDirectory(atPath: PolicyStore.directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        let s = try HistoryStore(readOnly: false)
        store = s
        return s
    }
}
