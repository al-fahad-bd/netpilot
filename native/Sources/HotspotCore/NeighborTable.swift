import Darwin
import Foundation

/// One ARP (IPv4) or NDP (IPv6) cache entry.
public struct NeighborEntry: Sendable {
    public let ip: IPAddress
    public let mac: MACAddress?     // nil = incomplete (resolution pending/failed)
    public let interface: String
    /// rmx_expire == 0. Meaningful for ARP only: every NDP entry reports 0 here.
    public let isPermanent: Bool
}

/// Reads the kernel neighbor caches directly through the routing sysctl
/// (the same source `arp -an` / `ndp -an` use). Unprivileged.
///
/// Caveat: entries expire (~20 min for ARP) for idle clients, so this is a
/// "recently active" signal, not a membership list. DHCP leases complement it.
public enum NeighborTable {
    public static func read() throws -> [NeighborEntry] {
        try dump(family: AF_INET) + dump(family: AF_INET6)
    }

    static func dump(family: Int32) throws -> [NeighborEntry] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, family, NET_RT_FLAGS, RTF_LLINFO]
        var len = 0
        guard sysctl(&mib, u_int(mib.count), nil, &len, nil, 0) == 0 else { throw CoreError.sysctl("NET_RT_FLAGS", errno) }
        if len == 0 { return [] }
        len += len / 4 + 1024 // the table can grow between the two calls
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, u_int(mib.count), &buf, &len, nil, 0) == 0 else { throw CoreError.sysctl("NET_RT_FLAGS", errno) }

        let hdrSize = MemoryLayout<rt_msghdr>.size
        var out: [NeighborEntry] = []
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + hdrSize <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: off, as: rt_msghdr.self)
                let msgLen = Int(hdr.rtm_msglen)
                guard msgLen > 0, off + msgLen <= len else { break }
                let end = off + msgLen
                var sa = off + hdrSize
                var dst: IPAddress?
                var mac: MACAddress?
                var ifIndex = Int(hdr.rtm_index)

                for i in 0..<Int(RTAX_MAX) where hdr.rtm_addrs & (1 << i) != 0 {
                    guard sa + 2 <= end else { break }
                    let saLen = Int(raw[sa])
                    let fam = Int32(raw[sa + 1])
                    if i == Int(RTAX_DST) {
                        if fam == AF_INET, saLen >= 8 {
                            dst = IPAddress(family: .v4, bytes: Array(raw[(sa + 4)..<(sa + 8)]))
                        } else if fam == AF_INET6, saLen >= 24 {
                            var b = Array(raw[(sa + 8)..<(sa + 24)])
                            // KAME embeds the scope id in bytes 2-3 of link-local addresses.
                            if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { b[2] = 0; b[3] = 0 }
                            dst = IPAddress(family: .v6, bytes: b)
                        }
                    } else if i == Int(RTAX_GATEWAY), fam == AF_LINK, saLen >= 8 {
                        let idx = Int(raw.loadUnaligned(fromByteOffset: sa + 2, as: UInt16.self))
                        if idx != 0 { ifIndex = idx }
                        let nlen = Int(raw[sa + 5]), alen = Int(raw[sa + 6])
                        let start = sa + 8 + nlen
                        if alen == 6, start + 6 <= end { mac = MACAddress(bytes: Array(raw[start..<(start + 6)])) }
                    }
                    sa += saLen > 0 ? ((saLen + 3) & ~3) : 4
                }

                if let dst {
                    var nameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                    let name = if_indextoname(UInt32(ifIndex), &nameBuf) != nil ? String(cString: nameBuf) : "?"
                    out.append(NeighborEntry(ip: dst, mac: mac, interface: name,
                                             isPermanent: hdr.rtm_rmx.rmx_expire == 0))
                }
                off += msgLen
            }
        }
        return out
    }
}

/// One record from /var/db/dhcpd_leases (written by bootpd for Internet Sharing).
/// The file is world-readable on macOS 15/26 but is not a documented interface:
/// treat it as best-effort and tolerate it being missing or reformatted.
public struct DHCPLease: Sendable {
    public let ip: IPAddress
    public let mac: MACAddress
    public let hostname: String?
    public let expires: Date?

    public var isActive: Bool { (expires ?? .distantPast) > Date() }

    public static let path = "/var/db/dhcpd_leases"

    public static func read(path: String = DHCPLease.path) -> [DHCPLease] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return parse(text)
    }

    public static func parse(_ text: String) -> [DHCPLease] {
        var leases: [DHCPLease] = []
        var fields: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "{" {
                fields = [:]
            } else if line == "}" {
                if let ipS = fields["ip_address"], let ip = IPAddress(ipS),
                   let macS = fields["hw_address"], let mac = MACAddress(macS) {
                    let exp = fields["lease"].flatMap { s -> Date? in
                        let hex = s.hasPrefix("0x") ? String(s.dropFirst(2)) : s
                        return UInt64(hex, radix: 16).map { Date(timeIntervalSince1970: TimeInterval($0)) }
                    }
                    leases.append(DHCPLease(ip: ip, mac: mac, hostname: fields["name"], expires: exp))
                }
                fields = [:]
            } else if let eq = line.firstIndex(of: "=") {
                fields[String(line[..<eq])] = String(line[line.index(after: eq)...])
            }
        }
        return leases
    }
}
