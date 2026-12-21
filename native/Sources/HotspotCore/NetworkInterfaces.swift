import Darwin
import Foundation

public enum CoreError: Error, CustomStringConvertible {
    case sysctl(String, Int32)
    case requiresRoot(String)
    case toolFailed(tool: String, args: [String], status: Int32, stderr: String)
    case invalidArgument(String)
    case notFound(String)
    case sharingNotActive
    case io(String)

    public var description: String {
        switch self {
        case let .sysctl(what, e): return "sysctl \(what) failed: \(String(cString: strerror(e)))"
        case let .requiresRoot(what): return "\(what) requires root (run with sudo)"
        case let .toolFailed(tool, args, status, stderr):
            return "\(tool) \(args.joined(separator: " ")) exited \(status): \(stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        case let .invalidArgument(m): return "invalid argument: \(m)"
        case let .notFound(m): return "not found: \(m)"
        case .sharingNotActive: return "macOS Internet Sharing is not active (no com.apple.NetworkSharing subnet in /etc/bootpd.plist)"
        case let .io(m): return m
        }
    }
}

public struct NetworkInterface: Sendable {
    public let name: String
    public let index: Int
    public var isUp: Bool
    public var isRunning: Bool
    public var mac: MACAddress?
    public var ipv4: [IPAddress] = []
    public var ipv6: [IPAddress] = []
    public var bytesIn: UInt64 = 0
    public var bytesOut: UInt64 = 0
}

public enum NetworkInterfaces {
    /// All interfaces with addresses (getifaddrs) and 64-bit byte counters (NET_RT_IFLIST2).
    /// No privileges required.
    public static func list() throws -> [NetworkInterface] {
        var byName: [String: NetworkInterface] = [:]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { throw CoreError.sysctl("getifaddrs", errno) }
        defer { freeifaddrs(ifap) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            var iface = byName[name] ?? NetworkInterface(
                name: name, index: Int(if_nametoindex(ifa.ifa_name)),
                isUp: flags & IFF_UP != 0, isRunning: flags & IFF_RUNNING != 0)
            if let sa = ifa.ifa_addr {
                switch Int32(sa.pointee.sa_family) {
                case AF_INET:
                    let ip = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p -> IPAddress? in
                        var a = p.pointee.sin_addr
                        return IPAddress(family: .v4, bytes: withUnsafeBytes(of: &a) { Array($0) })
                    }
                    if let ip { iface.ipv4.append(ip) }
                case AF_INET6:
                    let ip = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p -> IPAddress? in
                        var a = p.pointee.sin6_addr
                        return IPAddress(family: .v6, bytes: withUnsafeBytes(of: &a) { Array($0) })
                    }
                    if let ip { iface.ipv6.append(ip) }
                case AF_LINK:
                    let raw = UnsafeRawPointer(sa)
                    let nlen = Int(raw.load(fromByteOffset: 5, as: UInt8.self))
                    let alen = Int(raw.load(fromByteOffset: 6, as: UInt8.self))
                    if alen == 6 {
                        let bytes = (0..<6).map { raw.load(fromByteOffset: 8 + nlen + $0, as: UInt8.self) }
                        iface.mac = MACAddress(bytes: bytes)
                    }
                default: break
                }
            }
            byName[name] = iface
        }

        for (index, counters) in try interfaceCounters() {
            if let entry = byName.first(where: { $0.value.index == index }) {
                byName[entry.key]?.bytesIn = counters.0
                byName[entry.key]?.bytesOut = counters.1
            }
        }
        return byName.values.sorted { $0.index < $1.index }
    }

    /// 64-bit (ibytes, obytes) per interface index. getifaddrs only exposes 32-bit
    /// counters, which wrap after 4 GiB, so read if_msghdr2/if_data64 instead.
    public static func interfaceCounters() throws -> [Int: (UInt64, UInt64)] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, u_int(mib.count), nil, &len, nil, 0) == 0 else { throw CoreError.sysctl("NET_RT_IFLIST2", errno) }
        len += 4096
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, u_int(mib.count), &buf, &len, nil, 0) == 0 else { throw CoreError.sysctl("NET_RT_IFLIST2", errno) }

        var out: [Int: (UInt64, UInt64)] = [:]
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + 4 <= len {
                let msglen = Int(raw.loadUnaligned(fromByteOffset: off, as: UInt16.self))
                guard msglen > 0, off + msglen <= len else { break }
                let type = raw.load(fromByteOffset: off + 3, as: UInt8.self)
                if Int32(type) == RTM_IFINFO2, msglen >= MemoryLayout<if_msghdr2>.size {
                    let m = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                    out[Int(m.ifm_index)] = (m.ifm_data.ifi_ibytes, m.ifm_data.ifi_obytes)
                }
                off += msglen
            }
        }
        return out
    }
}

/// What macOS Internet Sharing is currently doing, read from the files it owns.
/// Nothing here is hardcoded: bridge100/en0 are discovered, not assumed.
public struct SharingContext: Sendable {
    /// com.apple.nat.plist NAT.Enabled
    public var natEnabled: Bool
    /// Upstream (internet) interface, e.g. en0 (Ethernet).
    public var upstreamInterface: String?
    /// Interfaces the user ticked in "To devices using" (e.g. en1 = Wi-Fi).
    public var sharingDevices: [String]
    /// The L3 interface clients live behind (bootpd serves DHCP on it), e.g. bridge100.
    public var lanInterface: String
    public var subnet: IPv4Network
    public var gateway: IPAddress
    public var dhcpRange: (IPAddress, IPAddress)?
    /// Non-link-local IPv6 addresses on the LAN interface (Internet Sharing assigns a ULA /64).
    public var lanIPv6: [IPAddress] = []

    public static let natPlist = "/Library/Preferences/SystemConfiguration/com.apple.nat.plist"
    public static let bootpdPlist = "/etc/bootpd.plist"

    public static func detect() throws -> SharingContext {
        let nat = (try? readPlist(natPlist))?["NAT"] as? [String: Any]
        let natEnabled = (nat?["Enabled"] as? Int ?? 0) == 1
        let upstream = (nat?["PrimaryInterface"] as? [String: Any])?["Device"] as? String
        let devices = nat?["SharingDevices"] as? [String] ?? []

        guard let bootpd = try? readPlist(bootpdPlist),
              let subnets = bootpd["Subnets"] as? [[String: Any]],
              let s = subnets.first(where: { ($0["_creator"] as? String) == "com.apple.NetworkSharing" }),
              let iface = s["interface"] as? String,
              let net = s["net_address"] as? String, let mask = s["net_mask"] as? String,
              let subnet = IPv4Network(address: net, mask: mask),
              let routerStr = s["dhcp_router"] as? String, let router = IPAddress(routerStr)
        else { throw CoreError.sharingNotActive }

        var range: (IPAddress, IPAddress)?
        if let r = s["net_range"] as? [String], r.count == 2, let a = IPAddress(r[0]), let b = IPAddress(r[1]) { range = (a, b) }

        // bootpd.plist can outlive a stopped share. Only call it active if the interface
        // is actually up and carries the gateway address right now.
        let live = try NetworkInterfaces.list().first { $0.name == iface }
        guard let live, live.isUp, live.ipv4.contains(router) else { throw CoreError.sharingNotActive }

        return SharingContext(natEnabled: natEnabled, upstreamInterface: upstream, sharingDevices: devices,
                              lanInterface: iface, subnet: subnet, gateway: router, dhcpRange: range,
                              lanIPv6: live.ipv6.filter { !$0.isIPv6LinkLocal })
    }

    static func readPlist(_ path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let d = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CoreError.io("\(path) is not a dictionary plist")
        }
        return d
    }
}
