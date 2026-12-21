import Foundation

/// Overall cap shared by every hotspot client. 0 = no cap in that direction.
///
/// dummynet on macOS passes a packet through one pipe per PF pass, so a "parent" pipe
/// above the per-device pipes is not possible. Instead every present client gets its
/// own pipes while a budget is set, and the helper splits the budget between them
/// (`BudgetAllocator`), re-balancing every few seconds by demand. The sum of all
/// device pipe rates never exceeds the budget, which makes the cap a hard one.
public struct GlobalBudget: Codable, Sendable, Equatable {
    public var downloadBps: Int
    public var uploadBps: Int

    public init(downloadBps: Int, uploadBps: Int) {
        self.downloadBps = downloadBps
        self.uploadBps = uploadBps
    }

    public var isActive: Bool { downloadBps > 0 || uploadBps > 0 }

    public func validate() throws {
        guard Bandwidth.validate(downloadBps), Bandwidth.validate(uploadBps) else {
            throw CoreError.invalidArgument(
                "budget must be 0 (none) or \(Bandwidth.minimumBps)–\(Bandwidth.maximumBps) bit/s per direction")
        }
    }
}

/// Splits a budget between devices: max-min fair over each device's demand, then the
/// remainder is shared out as headroom, so the shares always add up to the budget
/// (or to the sum of the devices' own caps, when that is smaller).
public enum BudgetAllocator {
    public struct Input: Sendable, Equatable {
        /// The device's own limit in this direction. 0 = none.
        public var cap: Int
        /// Measured throughput over the last interval. nil = unknown (split evenly).
        public var rateBps: Int?
        /// Its current share, used to tell whether it is pushing against it.
        public var share: Int?

        public init(cap: Int, rateBps: Int? = nil, share: Int? = nil) {
            self.cap = cap
            self.rateBps = rateBps
            self.share = share
        }
    }

    /// A device using at least this fraction of its share is treated as wanting more.
    static let saturation = 0.85
    static let quantum = 1_000

    public static func allocate(budget: Int, _ devices: [Input]) -> [Int] {
        guard budget > 0, !devices.isEmpty else { return devices.map { _ in 0 } }
        let caps = devices.map { $0.cap == 0 ? budget : min($0.cap, budget) }
        // Idle devices keep enough headroom to start a page load without waiting a tick.
        let floor = max(Bandwidth.minimumBps, budget / (4 * devices.count))
        let demands = zip(devices, caps).map { d, cap -> Int in
            guard let rate = d.rateBps else { return cap }
            if let share = d.share, share > 0, Double(rate) >= Double(share) * saturation { return cap }
            return min(cap, max(floor, rate + rate / 2))
        }
        var shares = waterfill(budget, demands)
        let rest = budget - shares.reduce(0, +)
        if rest > 0 {
            let extra = waterfill(rest, zip(caps, shares).map { $0 - $1 })
            shares = zip(shares, extra).map { $0 + $1 }
        }
        return shares.map { max(Bandwidth.minimumBps, $0 / quantum * quantum) }
    }

    /// Max-min fair split of `total` where nobody gets more than their demand.
    static func waterfill(_ total: Int, _ demands: [Int]) -> [Int] {
        var out = demands.map { _ in 0 }
        var remaining = total
        let order = demands.indices.sorted { demands[$0] < demands[$1] }
        for (k, i) in order.enumerated() {
            let give = min(max(0, demands[i]), remaining / (order.count - k))
            out[i] = give
            remaining -= give
        }
        return out
    }

    /// Re-configuring pipes is cheap but not free: ignore changes below ~10 %.
    public static func worthChanging(old: [Int?], new: [Int], budget: Int) -> Bool {
        guard old.count == new.count else { return true }
        // Over budget (the budget was lowered) must always be corrected.
        if old.reduce(0, { $0 + ($1 ?? 0) }) > budget { return true }
        let slack = max(budget / 50, Bandwidth.minimumBps)
        return zip(old, new).contains { o, n in
            guard let o else { return true }
            return abs(o - n) > max(slack, o / 10)
        }
    }
}
