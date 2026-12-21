import Foundation

/// Desired policy for one device, keyed by MAC (IP addresses are resolved at apply time).
public struct DevicePolicy: Codable, Sendable {
    public var mac: MACAddress
    /// Stable slot -> fixed pipe numbers and PF table name for this device.
    public var slot: Int
    public var name: String?
    /// Internet -> client. 0 = unlimited.
    public var downloadBps: Int
    /// Client -> internet. 0 = unlimited.
    public var uploadBps: Int
    public var limitEnabled: Bool
    public var blocked: Bool
    public var updatedAt: Date
    /// Added only so the global budget covers it (no limit, block or schedule of its own).
    /// Removed again when it leaves or the budget is turned off.
    public var auto: Bool? = nil
    /// Its current share of the global budget, set by the helper. nil = no budget.
    public var budgetDownloadBps: Int? = nil
    public var budgetUploadBps: Int? = nil
    /// What its schedules impose right now, set by the helper. nil = no schedule active.
    public var schedule: ScheduleEffect? = nil

    public var deviceId: String { "mac:\(mac)" }
    /// Blocked by the user or by an active schedule.
    public var isBlockedNow: Bool { blocked || schedule?.blocked == true }
    /// The device's own limit: an active schedule replaces the manual one.
    public var ownDownloadBps: Int { schedule.map(\.downloadBps) ?? (limitEnabled ? downloadBps : Bandwidth.unlimited) }
    public var ownUploadBps: Int { schedule.map(\.uploadBps) ?? (limitEnabled ? uploadBps : Bandwidth.unlimited) }
    /// What the pipe is configured to: own limit, tightened by the budget share.
    public var effectiveDownloadBps: Int { Bandwidth.tightest(ownDownloadBps, budgetDownloadBps ?? 0) }
    public var effectiveUploadBps: Int { Bandwidth.tightest(ownUploadBps, budgetUploadBps ?? 0) }
    /// Nothing set by the user: only kept for the budget.
    var isIdle: Bool { !limitEnabled && !blocked }
}

/// Everything the shaper owns. This is the *desired* state; the kernel holds the
/// *applied* state, and `PFDummynetShaper.verify` compares the two.
public struct ShaperState: Codable, Sendable {
    public var version = 1
    /// pf enable-reference token from `pfctl -E`, released by `pfctl -X` on restore.
    public var pfToken: String?
    /// Hook overrides for Phase 1 experiments. nil = the Internet Sharing LAN interface.
    public var uploadInterface: String?
    public var downloadInterface: String?
    public var devices: [DevicePolicy] = []
    /// Overall cap shared by all clients. nil = none.
    public var budget: GlobalBudget? = nil
    /// Time-based rules, evaluated by the helper.
    public var schedules: [ScheduleRule]? = nil

    public init() {}

    public var activeBudget: GlobalBudget? { budget.flatMap { $0.isActive ? $0 : nil } }

    public func policy(for mac: MACAddress) -> DevicePolicy? { devices.first { $0.mac == mac } }

    /// Returns the existing policy or a new unlimited one with the lowest free slot.
    public mutating func upsert(_ mac: MACAddress, _ change: (inout DevicePolicy) -> Void) throws {
        if let i = devices.firstIndex(where: { $0.mac == mac }) {
            change(&devices[i])
            devices[i].updatedAt = Date()
            return
        }
        let used = Set(devices.map(\.slot))
        guard let slot = (0..<ShaperLayout.maxSlots).first(where: { !used.contains($0) }) else {
            throw CoreError.invalidArgument("no free device slots (max \(ShaperLayout.maxSlots))")
        }
        var p = DevicePolicy(mac: mac, slot: slot, name: nil, downloadBps: 0, uploadBps: 0,
                             limitEnabled: false, blocked: false, updatedAt: Date())
        change(&p)
        devices.append(p)
    }

    public mutating func remove(_ mac: MACAddress) { devices.removeAll { $0.mac == mac } }
}

public enum PolicyStore {
    public static let directory = "/Library/Application Support/MacHotspotManager"
    public static var path: String { directory + "/shaper-state.json" }

    public static func load() throws -> ShaperState {
        guard FileManager.default.fileExists(atPath: path) else { return ShaperState() }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(ShaperState.self, from: data)
    }

    /// Root-owned directory (0755) and file (0644): readable for status, writable only by root.
    public static func save(_ state: ShaperState) throws {
        guard ToolRunner.isRoot else { throw CoreError.requiresRoot("saving policies") }
        let fm = FileManager.default
        try fm.createDirectory(atPath: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o755])
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(state).write(to: URL(fileURLWithPath: path), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
    }
}
