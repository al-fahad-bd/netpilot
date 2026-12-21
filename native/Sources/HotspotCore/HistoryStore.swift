import Darwin
import Foundation
import SQLite3

/// Bytes moved in one 15-minute bucket by one device (or the whole hotspot).
public struct UsageRow: Sendable, Equatable {
    public var bucket: Int64
    public var device: String
    public var down: UInt64
    public var up: UInt64

    public init(bucket: Int64, device: String, down: UInt64, up: UInt64) {
        self.bucket = bucket
        self.device = device
        self.down = down
        self.up = up
    }
}

public struct DayUsage: Sendable, Equatable {
    public var day: Date
    public var down: UInt64
    public var up: UInt64
}

public struct DeviceTotal: Sendable, Equatable {
    public var device: String
    public var down: UInt64
    public var up: UInt64
}

/// Traffic history in SQLite (Phase 6).
///
/// Written only by the privileged helper (root), once a minute; read directly and
/// read-only by the app. Rollback journal (not WAL) so that a reader needs nothing
/// but read permission on the file.
///
/// Rows are 15-minute buckets in UTC epoch seconds. 15 minutes divides every real
/// timezone offset (+5:30, +5:45, ...), so local calendar days are exact.
///
/// `device` is `mac:...` for a managed device (measured by its dummynet pipes) or
/// `*` for the whole hotspot (LAN bridge counters). Unmanaged devices are not
/// measured individually; `otherDevice` is derived as total minus managed.
public final class HistoryStore {
    public static let bucketSeconds: Int64 = 900
    public static let totalDevice = "*"
    public static let otherDevice = "*other"
    public static let defaultRetentionDays = 90
    public static let retentionRange = 7...3650
    public static var path: String { PolicyStore.directory + "/history.sqlite" }

    private var db: OpaquePointer?
    public let readOnly: Bool

    public init(path: String = HistoryStore.path, readOnly: Bool) throws {
        self.readOnly = readOnly
        let flags = (readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)) | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close(db)
            db = nil
            throw CoreError.io("cannot open history \(path): \(message)")
        }
        sqlite3_busy_timeout(db, 2000)
        if !readOnly {
            try migrate()
            chmod(path, 0o644)
        }
    }

    deinit { sqlite3_close(db) }

    public static func bucket(for date: Date) -> Int64 {
        let t = Int64(date.timeIntervalSince1970)
        return t - ((t % bucketSeconds) + bucketSeconds) % bucketSeconds
    }

    // MARK: Writing (helper)

    private func migrate() throws {
        try exec("""
        PRAGMA journal_mode=DELETE;
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS usage(
          bucket INTEGER NOT NULL, device TEXT NOT NULL,
          down INTEGER NOT NULL, up INTEGER NOT NULL,
          PRIMARY KEY(bucket, device)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS devices(
          id TEXT PRIMARY KEY, hostname TEXT,
          first_seen INTEGER NOT NULL, last_seen INTEGER NOT NULL);
        INSERT OR IGNORE INTO meta(key, value) VALUES('schema', '1');
        """)
    }

    /// Adds to existing buckets (counters are deltas, so writes accumulate).
    public func record(_ rows: [UsageRow]) throws {
        guard !rows.isEmpty else { return }
        try transaction {
            let sql = """
            INSERT INTO usage(bucket, device, down, up) VALUES(?, ?, ?, ?)
            ON CONFLICT(bucket, device) DO UPDATE SET down = down + excluded.down, up = up + excluded.up
            """
            for r in rows {
                try run(sql, .int(r.bucket), .text(r.device), .int(Int64(clamping: r.down)), .int(Int64(clamping: r.up)))
            }
        }
    }

    public func noteSeen(_ devices: [(id: String, hostname: String?)], at date: Date) throws {
        guard !devices.isEmpty else { return }
        let t = Int64(date.timeIntervalSince1970)
        try transaction {
            for d in devices {
                try run("""
                INSERT INTO devices(id, hostname, first_seen, last_seen) VALUES(?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET last_seen = excluded.last_seen,
                  hostname = COALESCE(excluded.hostname, hostname)
                """, .text(d.id), d.hostname.map { .text($0) } ?? .null, .int(t), .int(t))
            }
        }
    }

    public func prune(before date: Date) throws {
        let t = Int64(date.timeIntervalSince1970)
        try transaction {
            try run("DELETE FROM usage WHERE bucket < ?", .int(t))
            try run("DELETE FROM devices WHERE last_seen < ?", .int(t))
        }
    }

    public func clear() throws {
        try exec("DELETE FROM usage; DELETE FROM devices;")
    }

    public func setRetentionDays(_ days: Int) throws {
        guard Self.retentionRange.contains(days) else {
            throw CoreError.invalidArgument("retention must be \(Self.retentionRange.lowerBound)–\(Self.retentionRange.upperBound) days")
        }
        try run("INSERT INTO meta(key, value) VALUES('retentionDays', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                .text(String(days)))
    }

    // MARK: Reading

    public func retentionDays() throws -> Int {
        try query("SELECT value FROM meta WHERE key = 'retentionDays'") { Int(Self.text($0, 0) ?? "") }.first.flatMap { $0 }
            ?? Self.defaultRetentionDays
    }

    public func oldestBucket() throws -> Int64? {
        try query("SELECT MIN(bucket) FROM usage") { sqlite3_column_type($0, 0) == SQLITE_NULL ? nil : sqlite3_column_int64($0, 0) }
            .first.flatMap { $0 }
    }

    /// All rows with from <= bucket < to.
    public func rows(from: Date, to: Date) throws -> [UsageRow] {
        try query("SELECT bucket, device, down, up FROM usage WHERE bucket >= ? AND bucket < ? ORDER BY bucket",
                  .int(Int64(from.timeIntervalSince1970)), .int(Int64(to.timeIntervalSince1970))) { s in
            UsageRow(bucket: sqlite3_column_int64(s, 0), device: Self.text(s, 1) ?? "",
                     down: UInt64(max(0, sqlite3_column_int64(s, 2))), up: UInt64(max(0, sqlite3_column_int64(s, 3))))
        }
    }

    public func hostnames() throws -> [String: String] {
        var out: [String: String] = [:]
        for (id, host) in try query("SELECT id, hostname FROM devices WHERE hostname IS NOT NULL", map: { (Self.text($0, 0) ?? "", Self.text($0, 1) ?? "") }) {
            out[id] = host
        }
        return out
    }

    // MARK: Aggregation (pure)

    /// Rows for one series: nil = whole hotspot, `otherDevice` = total minus managed
    /// devices (per bucket, never negative), otherwise that device.
    public static func series(_ rows: [UsageRow], device: String?) -> [UsageRow] {
        switch device {
        case nil: return rows.filter { $0.device == totalDevice }
        case otherDevice?: return otherRows(rows)
        case let id?: return rows.filter { $0.device == id }
        }
    }

    static func otherRows(_ rows: [UsageRow]) -> [UsageRow] {
        var total: [Int64: (UInt64, UInt64)] = [:], managed: [Int64: (UInt64, UInt64)] = [:]
        for r in rows {
            if r.device == totalDevice {
                total[r.bucket, default: (0, 0)].0 += r.down
                total[r.bucket, default: (0, 0)].1 += r.up
            } else {
                managed[r.bucket, default: (0, 0)].0 += r.down
                managed[r.bucket, default: (0, 0)].1 += r.up
            }
        }
        return total.keys.sorted().map { b in
            let t = total[b]!, m = managed[b] ?? (0, 0)
            return UsageRow(bucket: b, device: otherDevice, down: t.0 > m.0 ? t.0 - m.0 : 0, up: t.1 > m.1 ? t.1 - m.1 : 0)
        }
    }

    /// One entry per local calendar day in [from, to), zeros included.
    public static func daily(_ rows: [UsageRow], from: Date, to: Date, calendar: Calendar) -> [DayUsage] {
        var days: [DayUsage] = []
        var index: [Date: Int] = [:]
        var day = calendar.startOfDay(for: from)
        while day < to {
            index[day] = days.count
            days.append(DayUsage(day: day, down: 0, up: 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        for r in rows {
            let d = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(r.bucket)))
            if let i = index[d] {
                days[i].down += r.down
                days[i].up += r.up
            }
        }
        return days
    }

    /// Per managed device plus `otherDevice`, largest first; idle entries dropped.
    public static func perDevice(_ rows: [UsageRow]) -> [DeviceTotal] {
        var sums: [String: DeviceTotal] = [:]
        for r in rows where r.device != totalDevice {
            sums[r.device, default: DeviceTotal(device: r.device, down: 0, up: 0)].down += r.down
            sums[r.device, default: DeviceTotal(device: r.device, down: 0, up: 0)].up += r.up
        }
        var out = Array(sums.values)
        let other = otherRows(rows).reduce(DeviceTotal(device: otherDevice, down: 0, up: 0)) {
            DeviceTotal(device: otherDevice, down: $0.down + $1.down, up: $0.up + $1.up)
        }
        out.append(other)
        return out.filter { $0.down + $0.up > 0 }.sorted { $0.down + $0.up > $1.down + $1.up }
    }

    // MARK: SQLite plumbing

    enum Value { case int(Int64), text(String), null }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var errorMessage: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed" }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CoreError.io("history: \(errorMessage)") }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw CoreError.io("history: \(errorMessage)")
        }
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case .int(let x): sqlite3_bind_int64(stmt, n, x)
            case .text(let s): sqlite3_bind_text(stmt, n, s, -1, Self.transient)
            case .null: sqlite3_bind_null(stmt, n)
            }
        }
        return stmt
    }

    private func run(_ sql: String, _ values: Value...) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw CoreError.io("history: \(errorMessage)") }
    }

    private func query<T>(_ sql: String, _ values: Value..., map: (OpaquePointer) -> T) throws -> [T] {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw CoreError.io("history: \(errorMessage)") }
            out.append(map(stmt))
        }
        return out
    }

    private static func text(_ s: OpaquePointer, _ col: Int32) -> String? {
        sqlite3_column_text(s, col).map { String(cString: $0) }
    }

}

/// Turns cumulative kernel counters into per-sample byte deltas.
public struct CounterDeltas: Sendable {
    private var last: [String: UInt64] = [:]

    public init() {}

    /// Bytes since the previous sample of `key`. The first sample only sets the
    /// baseline. A counter that went backwards was reset (interface or pipe
    /// recreated), so its new value is all traffic since the reset.
    public mutating func delta(_ key: String, _ value: UInt64) -> UInt64 {
        defer { last[key] = value }
        guard let prev = last[key] else { return 0 }
        return value >= prev ? value - prev : value
    }

    public mutating func retain(_ keys: Set<String>) {
        last = last.filter { keys.contains($0.key) }
    }
}
