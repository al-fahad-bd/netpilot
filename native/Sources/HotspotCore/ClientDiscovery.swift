import Foundation

/// A hotspot client as seen right now. Identity is the MAC address.
public struct HotspotClient: Sendable {
    public let mac: MACAddress
    public var hostname: String?
    /// IPv4 addresses the client currently holds (ARP-confirmed or active lease).
    public var ipv4: [IPAddress]
    /// Non-link-local IPv6 addresses from NDP. Must be shaped too, or IPv6 bypasses IPv4 rules.
    public var ipv6: [IPAddress]
    /// Present in the bridge's neighbor cache with a resolved MAC (recently active).
    public var inNeighborCache: Bool
    public var lease: DHCPLease?

    public var deviceId: String { "mac:\(mac)" }
    public var isConnected: Bool { inNeighborCache }
    /// Randomized "private Wi-Fi" address: identity may change if the client rotates it.
    public var hasRandomizedMAC: Bool { mac.isLocallyAdministered }
    /// Every address PF rules must match for this device.
    public var shapeableAddresses: [IPAddress] { (ipv4 + ipv6).sorted() }
}

public enum ClientDiscovery {
    /// Merge DHCP leases (identity, hostname, survives idle) with the neighbor caches
    /// (liveness, IPv6, static-IP clients) for the sharing interface.
    public static func discover(context: SharingContext,
                                neighbors: [NeighborEntry]? = nil,
                                leases: [DHCPLease]? = nil) throws -> [HotspotClient] {
        let neighbors = try neighbors ?? NeighborTable.read()
        let leases = leases ?? DHCPLease.read()
        // Exclude the Mac's own addresses by MAC. (rmx_expire is 0 for *every* NDP entry,
        // so "permanent" cannot be used to spot our own IPv6 addresses.)
        let ownMACs = Set(try NetworkInterfaces.list().compactMap(\.mac))
        let lan = neighbors.filter { n in
            n.interface == context.lanInterface && !(n.mac.map(ownMACs.contains) ?? false)
                && !(n.ip.family == .v4 && n.isPermanent)
        }

        var clients: [MACAddress: HotspotClient] = [:]
        func entry(_ mac: MACAddress) -> HotspotClient {
            clients[mac] ?? HotspotClient(mac: mac, hostname: nil, ipv4: [], ipv6: [], inNeighborCache: false, lease: nil)
        }

        // IPv4 owners according to ARP right now; ARP beats a stale lease.
        var arpOwner: [IPAddress: MACAddress] = [:]
        for n in lan {
            guard let mac = n.mac, !mac.isMulticast, !n.ip.isMulticast else { continue }
            var c = entry(mac)
            if n.ip.family == .v4 {
                guard context.subnet.contains(n.ip), n.ip != context.gateway else { continue }
                arpOwner[n.ip] = mac
                if !c.ipv4.contains(n.ip) { c.ipv4.append(n.ip) }
                c.inNeighborCache = true
            } else if !n.ip.isIPv6LinkLocal {
                if !c.ipv6.contains(n.ip) { c.ipv6.append(n.ip) }
                c.inNeighborCache = true
            } else {
                c.inNeighborCache = true
            }
            clients[mac] = c
        }

        // Newest lease per MAC (the file keeps history).
        var newest: [MACAddress: DHCPLease] = [:]
        for l in leases where context.subnet.contains(l.ip) {
            if let prev = newest[l.mac], (prev.expires ?? .distantPast) >= (l.expires ?? .distantPast) { continue }
            newest[l.mac] = l
        }
        for (mac, l) in newest {
            var c = entry(mac)
            c.lease = l
            if let h = l.hostname, !h.isEmpty { c.hostname = h }
            // Only trust a lease IP if it is still valid and ARP does not say another MAC owns it.
            if l.isActive, arpOwner[l.ip] == nil || arpOwner[l.ip] == mac, !c.ipv4.contains(l.ip) {
                c.ipv4.append(l.ip)
            }
            clients[mac] = c
        }

        return clients.values.map { c in
            var c = c
            c.ipv4.sort(); c.ipv6.sort()
            return c
        }.sorted { a, b in
            if a.isConnected != b.isConnected { return a.isConnected }
            return (a.ipv4.first ?? a.ipv6.first ?? IPAddress("255.255.255.255")!) < (b.ipv4.first ?? b.ipv6.first ?? IPAddress("255.255.255.255")!)
        }
    }
}
