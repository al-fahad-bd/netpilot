import Foundation

/// Names shared by the app, the launchd plist and the privileged helper.
public enum HelperIdentity {
    public static let machServiceName = "com.machotspotmanager.helper"
    public static let launchdPlistName = "com.machotspotmanager.helper.plist"
    /// Code-signing identifier of the helper binary.
    public static let helperIdentifier = "com.machotspotmanager.helper"
    /// Bundle / code-signing identifier of the app (the only accepted XPC client).
    public static let appIdentifier = "com.machotspotmanager.app"
    /// Bumped whenever HelperRequest / HelperResponse change incompatibly.
    public static let protocolVersion = 3
    /// Room for a full schedule list (ScheduleRule.maxRules).
    public static let maxRequestBytes = 128 * 1024
}

/// The entire XPC surface: one JSON request in, one JSON response out.
/// Keeping the interface to a single method means the helper decodes into typed,
/// validated values in exactly one place. There is no command that runs a shell,
/// takes a path, or passes text through to pfctl/dnctl.
@objc public protocol HotspotHelperXPC {
    func perform(_ request: Data, withReply reply: @escaping (Data) -> Void)
}

public enum HelperCommand: String, Codable, Sendable {
    /// Version / liveness.
    case hello
    /// Cached verification plus fresh per-device pipe counters.
    case snapshot
    case setLimit, removeLimit, block, unblock, forget
    /// Re-apply every stored policy.
    case reapply
    /// Remove all kernel objects we own and forget all policies.
    case restore
    /// Set history retention (`retentionDays`) and prune now.
    case configureHistory
    /// Delete all recorded traffic history.
    case clearHistory
    /// Set the global budget (`downloadBps`, `uploadBps`; 0 = none in that direction).
    case setBudget
    /// Replace every schedule rule (`schedules`).
    case setSchedules
}

public struct HelperRequest: Codable, Sendable {
    public var protocolVersion: Int
    public var command: HelperCommand
    public var mac: String?
    public var downloadBps: Int?
    public var uploadBps: Int?
    public var retentionDays: Int?
    public var schedules: [ScheduleRule]?

    public init(_ command: HelperCommand, mac: String? = nil, downloadBps: Int? = nil, uploadBps: Int? = nil,
                retentionDays: Int? = nil, schedules: [ScheduleRule]? = nil) {
        self.retentionDays = retentionDays
        self.schedules = schedules
        self.protocolVersion = HelperIdentity.protocolVersion
        self.command = command
        self.mac = mac
        self.downloadBps = downloadBps
        self.uploadBps = uploadBps
    }
}

public struct HelperDeviceReport: Codable, Sendable {
    public var mac: String
    public var limitEnabled: Bool
    public var blocked: Bool
    public var downloadBps: Int
    public var uploadBps: Int
    /// True only when the kernel matches the desired policy (see PFDummynetShaper.verify).
    public var verified: Bool
    public var problems: [String]
    public var addresses: [String]
    /// Cumulative dummynet pipe counters (reset when a pipe is reconfigured). nil = pipe missing.
    public var downloadBytes: UInt64?
    public var uploadBytes: UInt64?
    public var downloadDrops: UInt64?
    public var uploadDrops: UInt64?
    /// Active schedule, share of the global budget, and what the pipes are set to.
    public var schedule: ScheduleEffect?
    public var budgetDownloadBps: Int?
    public var budgetUploadBps: Int?
    public var effectiveDownloadBps: Int?
    public var effectiveUploadBps: Int?
    public var auto: Bool?

    public init(mac: String, limitEnabled: Bool, blocked: Bool, downloadBps: Int, uploadBps: Int,
                verified: Bool, problems: [String], addresses: [String],
                downloadBytes: UInt64?, uploadBytes: UInt64?, downloadDrops: UInt64?, uploadDrops: UInt64?) {
        self.mac = mac
        self.limitEnabled = limitEnabled
        self.blocked = blocked
        self.downloadBps = downloadBps
        self.uploadBps = uploadBps
        self.verified = verified
        self.problems = problems
        self.addresses = addresses
        self.downloadBytes = downloadBytes
        self.uploadBytes = uploadBytes
        self.downloadDrops = downloadDrops
        self.uploadDrops = uploadDrops
    }
}

/// How the global budget is being enforced right now (refreshed every loop tick).
public struct HelperBudgetReport: Codable, Sendable {
    public var downloadBps: Int
    public var uploadBps: Int
    /// Sum of the shares handed out to devices that are not blocked.
    public var allocatedDownloadBps: Int
    public var allocatedUploadBps: Int
    /// Present clients covered by the budget, and any that are not (yet).
    public var coveredClients: Int
    public var uncoveredClients: Int
    /// True when every present client is covered, shares stay within the budget and
    /// every covered device's pipes verified against the kernel.
    public var enforced: Bool
    public var problems: [String]

    public init(downloadBps: Int, uploadBps: Int, allocatedDownloadBps: Int, allocatedUploadBps: Int,
                coveredClients: Int, uncoveredClients: Int, enforced: Bool, problems: [String]) {
        self.downloadBps = downloadBps
        self.uploadBps = uploadBps
        self.allocatedDownloadBps = allocatedDownloadBps
        self.allocatedUploadBps = allocatedUploadBps
        self.coveredClients = coveredClients
        self.uncoveredClients = uncoveredClients
        self.enforced = enforced
        self.problems = problems
    }
}

public enum HelperErrorCode: String, Codable, Sendable {
    case invalidArgument = "INVALID_ARGUMENT"
    case sharingInactive = "SHARING_INACTIVE"
    case notFound = "NOT_FOUND"
    case unsupportedProtocol = "UNSUPPORTED_PROTOCOL"
    case failed = "FAILED"
}

public struct HelperResponse: Codable, Sendable {
    public var ok: Bool
    public var errorCode: HelperErrorCode?
    public var error: String?
    public var protocolVersion = HelperIdentity.protocolVersion
    public var helperVersion: String?
    public var pid: Int32?
    public var startedAt: Date?
    public var devices: [HelperDeviceReport] = []
    public var verifiedAt: Date?
    /// Last background (re)apply failure, if the most recent attempt failed.
    public var lastError: String?
    /// Traffic history: retention in effect, and the last write failure if any.
    public var historyRetentionDays: Int?
    public var historyError: String?
    /// nil when no budget is set.
    public var budget: HelperBudgetReport?

    public init(ok: Bool) { self.ok = ok }

    public static func failure(_ code: HelperErrorCode, _ message: String) -> HelperResponse {
        var r = HelperResponse(ok: false)
        r.errorCode = code
        r.error = message
        return r
    }

    public func report(for mac: MACAddress) -> HelperDeviceReport? {
        devices.first { MACAddress($0.mac) == mac }
    }
}

public enum HelperCoding {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
