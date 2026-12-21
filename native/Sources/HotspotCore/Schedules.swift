import Foundation

public enum ScheduleAction: String, Codable, Sendable {
    case limit, block
}

/// A time-of-day policy for one device, evaluated by the privileged helper in local
/// time, so it keeps working while the app is closed and after a reboot.
///
/// The window is [start, end). `end <= start` wraps past midnight, and the day check
/// then applies to the day the window *started*: "Fri 22:00–07:00" is active on
/// Saturday 02:00. `start == end` means the whole day.
public struct ScheduleRule: Codable, Sendable, Equatable {
    public var id: String
    public var mac: MACAddress
    /// Bit 0 = Sunday … bit 6 = Saturday (Calendar weekday − 1).
    public var days: Int
    public var startMinute: Int
    public var endMinute: Int
    public var action: ScheduleAction
    /// Replaces the device's own limit while active. 0 = unlimited in that direction.
    public var downloadBps: Int
    public var uploadBps: Int
    public var enabled: Bool

    public static let everyDay = 0b111_1111
    public static let weekdays = 0b011_1110
    public static let weekends = 0b100_0001
    public static let maxRules = 200

    public init(id: String, mac: MACAddress, days: Int, startMinute: Int, endMinute: Int,
                action: ScheduleAction, downloadBps: Int = 0, uploadBps: Int = 0, enabled: Bool = true) {
        self.id = id
        self.mac = mac
        self.days = days
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.action = action
        self.downloadBps = downloadBps
        self.uploadBps = uploadBps
        self.enabled = enabled
    }

    public func validate() throws {
        guard id.range(of: #"^[A-Za-z0-9_.-]{1,64}$"#, options: .regularExpression) != nil else {
            throw CoreError.invalidArgument("schedule id must be 1–64 letters, digits, '.', '_' or '-'")
        }
        guard !mac.isMulticast else { throw CoreError.invalidArgument("schedule \(id): mac must be unicast") }
        guard (1...Self.everyDay).contains(days) else { throw CoreError.invalidArgument("schedule \(id): pick at least one day") }
        guard (0..<1440).contains(startMinute), (0..<1440).contains(endMinute) else {
            throw CoreError.invalidArgument("schedule \(id): times must be 00:00–23:59")
        }
        guard Bandwidth.validate(downloadBps), Bandwidth.validate(uploadBps) else {
            throw CoreError.invalidArgument(
                "schedule \(id): limits must be 0 (unlimited) or \(Bandwidth.minimumBps)–\(Bandwidth.maximumBps) bit/s")
        }
    }

    public func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let today = (c.weekday ?? 1) - 1
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        func on(_ day: Int) -> Bool { days & (1 << ((day + 7) % 7)) != 0 }
        if startMinute == endMinute { return on(today) }
        if startMinute < endMinute { return on(today) && minute >= startMinute && minute < endMinute }
        return (minute >= startMinute && on(today)) || (minute < endMinute && on(today - 1))
    }
}

/// What the device's active schedules impose right now. Stored in the device policy
/// by the helper, so rendering and verification never depend on the clock.
public struct ScheduleEffect: Codable, Sendable, Equatable {
    public var blocked: Bool
    /// Only meaningful when not blocked. 0 = unlimited.
    public var downloadBps: Int
    public var uploadBps: Int
    public var ruleIds: [String]

    /// Block wins over limit; several active limits combine to the tightest per direction.
    public static func evaluate(_ rules: [ScheduleRule], at date: Date, calendar: Calendar = .current) -> ScheduleEffect? {
        let active = rules.filter { $0.isActive(at: date, calendar: calendar) }
        guard !active.isEmpty else { return nil }
        let limits = active.filter { $0.action == .limit }
        return ScheduleEffect(
            blocked: active.contains { $0.action == .block },
            downloadBps: limits.map(\.downloadBps).reduce(limits.isEmpty ? 0 : limits[0].downloadBps, Bandwidth.tightest),
            uploadBps: limits.map(\.uploadBps).reduce(limits.isEmpty ? 0 : limits[0].uploadBps, Bandwidth.tightest),
            ruleIds: active.map(\.id).sorted())
    }
}

extension Bandwidth {
    /// The stricter of two limits where 0 means unlimited.
    public static func tightest(_ a: Int, _ b: Int) -> Int {
        if a == 0 { return b }
        if b == 0 { return a }
        return min(a, b)
    }
}
