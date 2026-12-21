import Foundation

/// Runtime fields of the desired state: which schedules are active, which clients the
/// global budget covers, and each device's share of it. The helper keeps these in step
/// with the clock and the network; `PolicyEngine.mutate` runs `sync` before every apply,
/// so the kernel is always converged onto a consistent state.
extension ShaperState {
    /// Returns true if anything changed (and the kernel needs a re-apply).
    @discardableResult
    public mutating func sync(now: Date, clients: [HotspotClient], calendar: Calendar = .current) throws -> Bool {
        let before = try fingerprint()
        try ensureScheduledDevicesManaged()
        applySchedules(at: now, calendar: calendar)
        try syncBudgetMembers(clients)
        _ = rebalanceBudget(rates: nil)
        return try fingerprint() != before
    }

    /// Re-splits the budget from measured per-device rates. Returns true if any share changed.
    public mutating func rebalanceBudget(rates: [MACAddress: (down: Int, up: Int)]?) -> Bool {
        let b = activeBudget ?? GlobalBudget(downloadBps: 0, uploadBps: 0)
        let down = allocate(b.downloadBps, share: \.budgetDownloadBps, cap: \.ownDownloadBps, rates: rates?.mapValues(\.down))
        let up = allocate(b.uploadBps, share: \.budgetUploadBps, cap: \.ownUploadBps, rates: rates?.mapValues(\.up))
        return down || up
    }

    /// Sum of the shares handed out, per direction.
    public var allocatedBudget: (down: Int, up: Int) {
        let live = devices.filter { !$0.isBlockedNow }
        return (live.reduce(0) { $0 + ($1.budgetDownloadBps ?? 0) }, live.reduce(0) { $0 + ($1.budgetUploadBps ?? 0) })
    }

    public func schedules(for mac: MACAddress) -> [ScheduleRule] { (schedules ?? []).filter { $0.mac == mac } }

    // MARK: -

    private mutating func ensureScheduledDevicesManaged() throws {
        for mac in Set((schedules ?? []).map(\.mac)).sorted() where policy(for: mac) == nil {
            try upsert(mac) { _ in }
        }
    }

    private mutating func applySchedules(at now: Date, calendar: Calendar) {
        for i in devices.indices {
            let effect = ScheduleEffect.evaluate(schedules(for: devices[i].mac), at: now, calendar: calendar)
            if devices[i].schedule != effect { devices[i].schedule = effect }
        }
    }

    /// While a budget is set every present client must have pipes, or it would bypass it.
    private mutating func syncBudgetMembers(_ clients: [HotspotClient]) throws {
        let present = Set(clients.filter { $0.isConnected || ($0.lease?.isActive ?? false) }.map(\.mac))
        let scheduled = Set((schedules ?? []).map(\.mac))
        // A device the user acted on is theirs now, not the budget's.
        for i in devices.indices where devices[i].auto == true && (!devices[i].isIdle || scheduled.contains(devices[i].mac)) {
            devices[i].auto = nil
        }
        if activeBudget != nil {
            for mac in present.sorted() where policy(for: mac) == nil {
                try upsert(mac) { $0.auto = true }
            }
            devices.removeAll { $0.auto == true && !present.contains($0.mac) }
        } else {
            devices.removeAll { $0.auto == true }
        }
    }

    private mutating func allocate(_ budget: Int, share: WritableKeyPath<DevicePolicy, Int?>,
                                   cap: KeyPath<DevicePolicy, Int>, rates: [MACAddress: Int]?) -> Bool {
        var changed = false
        func set(_ i: Int, _ v: Int?) {
            if devices[i][keyPath: share] != v { devices[i][keyPath: share] = v; changed = true }
        }
        let eligible = devices.indices.filter { !devices[$0].isBlockedNow }
        for i in devices.indices where devices[i].isBlockedNow { set(i, nil) }
        guard budget > 0 else {
            for i in eligible { set(i, nil) }
            return changed
        }
        guard !eligible.isEmpty else { return changed }
        let old = eligible.map { devices[$0][keyPath: share] }
        let new = BudgetAllocator.allocate(budget: budget, eligible.map {
            BudgetAllocator.Input(cap: devices[$0][keyPath: cap], rateBps: rates?[devices[$0].mac],
                                  share: devices[$0][keyPath: share])
        })
        // Without measurements only fix what is unsafe: a device without a share, or too much handed out.
        let unsafe = old.contains(nil) || old.reduce(0, { $0 + ($1 ?? 0) }) > budget
        guard unsafe || (rates != nil && BudgetAllocator.worthChanging(old: old, new: new, budget: budget)) else {
            return changed
        }
        for (k, i) in eligible.enumerated() { set(i, new[k]) }
        return changed
    }

    private func fingerprint() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        e.dateEncodingStrategy = .iso8601
        return try e.encode(devices)
    }
}
