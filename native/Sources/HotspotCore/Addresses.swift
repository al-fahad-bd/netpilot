import Darwin
import Foundation

/// A 48-bit hardware address. Preferred device identity (IPs change; MACs mostly do not).
public struct MACAddress: Hashable, Codable, Comparable, CustomStringConvertible, Sendable {
    public let octets: [UInt8]

    public init?(bytes: [UInt8]) {
        guard bytes.count == 6 else { return nil }
        octets = bytes
    }

    /// Accepts `d2:7a:39:6:5:df`, `D2-7A-39-06-05-DF`, and the bootpd form `1,d2:7a:...`.
    public init?(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("1,") { s.removeFirst(2) }
        let parts = s.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        for p in parts {
            guard (1...2).contains(p.count), let b = UInt8(p, radix: 16) else { return nil }
            bytes.append(b)
        }
        octets = bytes
    }

    public var description: String { octets.map { String(format: "%02x", $0) }.joined(separator: ":") }

    /// Locally-administered bit set: almost always a randomized/private Wi-Fi address
    /// (iOS/Android/macOS "Private Wi-Fi Address"). Such identities can change.
    public var isLocallyAdministered: Bool { octets[0] & 0x02 != 0 }
    public var isMulticast: Bool { octets[0] & 0x01 != 0 }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let m = MACAddress(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad MAC \(s)"))
        }
        self = m
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    public static func < (a: MACAddress, b: MACAddress) -> Bool { a.octets.lexicographicallyPrecedes(b.octets) }
}

public enum IPFamily: String, Codable, Sendable { case v4, v6 }

/// A validated, canonicalised IP address. Construction is the validation step: anything
/// that reaches a PF ruleset has been through inet_pton/inet_ntop.
public struct IPAddress: Hashable, Codable, Comparable, CustomStringConvertible, Sendable {
    public let family: IPFamily
    public let bytes: [UInt8]

    public init?(_ string: String) {
        var v4 = in_addr()
        if inet_pton(AF_INET, string, &v4) == 1 {
            family = .v4
            bytes = withUnsafeBytes(of: &v4) { Array($0) }
            return
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, string, &v6) == 1 {
            family = .v6
            bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return
        }
        return nil
    }

    public init?(family: IPFamily, bytes: [UInt8]) {
        guard bytes.count == (family == .v4 ? 4 : 16) else { return nil }
        self.family = family
        self.bytes = bytes
    }

    public var description: String {
        var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        let af = family == .v4 ? AF_INET : AF_INET6
        let ok = bytes.withUnsafeBytes { inet_ntop(af, $0.baseAddress, &buf, socklen_t(buf.count)) } != nil
        return ok ? String(cString: buf) : "?"
    }

    public var isIPv6LinkLocal: Bool { family == .v6 && bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 }
    public var isMulticast: Bool { family == .v4 ? (bytes[0] & 0xf0) == 0xe0 : bytes[0] == 0xff }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let ip = IPAddress(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad IP \(s)"))
        }
        self = ip
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }

    public static func < (a: IPAddress, b: IPAddress) -> Bool {
        if a.family != b.family { return a.family == .v4 }
        return a.bytes.lexicographicallyPrecedes(b.bytes)
    }
}

/// An IPv4 network (address + prefix length).
public struct IPv4Network: Hashable, Codable, CustomStringConvertible, Sendable {
    public let network: UInt32
    public let prefixLength: Int

    public init?(address: String, mask: String) {
        guard let a = IPAddress(address), a.family == .v4, let m = IPAddress(mask), m.family == .v4 else { return nil }
        let mv = m.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let av = a.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let len = mv.nonzeroBitCount
        // Reject non-contiguous masks.
        guard len == 0 || mv == UInt32.max << (32 - len) else { return nil }
        network = av & mv
        prefixLength = len
    }

    public func contains(_ ip: IPAddress) -> Bool {
        guard ip.family == .v4 else { return false }
        let v = ip.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let mask: UInt32 = prefixLength == 0 ? 0 : UInt32.max << (32 - prefixLength)
        return v & mask == network
    }

    public var description: String {
        let b = [24, 16, 8, 0].map { String((network >> UInt32($0)) & 0xff) }
        return b.joined(separator: ".") + "/\(prefixLength)"
    }
}

/// Bandwidth in integer bits per second. 0 means "unlimited".
/// 1 Mbps = 1,000,000 bit/s (decimal, network convention). Not MB/s.
public enum Bandwidth {
    public static let unlimited = 0
    /// dummynet cannot usefully shape below this; reject rather than silently misbehave.
    public static let minimumBps = 8_000
    /// dummynet stores pipe bandwidth in a 32-bit field.
    public static let maximumBps = 4_000_000_000

    /// Parses `unlimited`, `0`, `5M`, `5Mbps`, `512K`, `2.5m`, `3000000`.
    public static func parse(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t == "unlimited" || t == "none" || t == "0" { return unlimited }
        var numPart = t
        var mult = 1.0
        for (suffix, m) in [("gbps", 1e9), ("mbps", 1e6), ("kbps", 1e3), ("bps", 1.0), ("g", 1e9), ("m", 1e6), ("k", 1e3)] {
            if numPart.hasSuffix(suffix) {
                numPart.removeLast(suffix.count)
                mult = m
                break
            }
        }
        guard let v = Double(numPart), v.isFinite, v > 0 else { return nil }
        let bps = Int((v * mult).rounded())
        return validate(bps) ? bps : nil
    }

    public static func validate(_ bps: Int) -> Bool {
        bps == unlimited || (minimumBps...maximumBps).contains(bps)
    }

    public static func format(_ bps: Int) -> String {
        if bps == unlimited { return "unlimited" }
        if bps >= 1_000_000 { return String(format: "%.2f Mbps", Double(bps) / 1e6) }
        return String(format: "%.0f Kbps", Double(bps) / 1e3)
    }
}
