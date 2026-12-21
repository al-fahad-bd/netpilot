import XCTest
@testable import HotspotCore

final class AddressTests: XCTestCase {
    func testMACParsingNormalises() {
        XCTAssertEqual(MACAddress("1,d2:7a:39:6:5:df")?.description, "d2:7a:39:06:05:df")
        XCTAssertEqual(MACAddress("D2-7A-39-06-05-DF")?.description, "d2:7a:39:06:05:df")
        XCTAssertNil(MACAddress("d2:7a:39:06:05"))
        XCTAssertNil(MACAddress("zz:7a:39:06:05:df"))
        XCTAssertTrue(MACAddress("d2:7a:39:06:05:df")!.isLocallyAdministered)
        XCTAssertFalse(MACAddress("88:52:eb:a9:9c:e4")!.isLocallyAdministered)
    }

    func testIPValidationRejectsInjection() {
        XCTAssertNil(IPAddress("192.168.2.77; rm -rf /"))
        XCTAssertNil(IPAddress("192.168.2.77 } pass"))
        XCTAssertEqual(IPAddress("fd58:0cef:d427:203d:0000:0000:0000:0001")?.description, "fd58:cef:d427:203d::1")
    }

    func testIPv4Network() {
        let n = IPv4Network(address: "192.168.2.0", mask: "255.255.255.0")!
        XCTAssertEqual(n.description, "192.168.2.0/24")
        XCTAssertTrue(n.contains(IPAddress("192.168.2.77")!))
        XCTAssertFalse(n.contains(IPAddress("192.168.3.1")!))
        XCTAssertNil(IPv4Network(address: "192.168.2.0", mask: "255.0.255.0"))
    }

    func testBandwidthParsingIsBitsNotBytes() {
        XCTAssertEqual(Bandwidth.parse("5M"), 5_000_000)
        XCTAssertEqual(Bandwidth.parse("5Mbps"), 5_000_000)
        XCTAssertEqual(Bandwidth.parse("2.5m"), 2_500_000)
        XCTAssertEqual(Bandwidth.parse("256K"), 256_000)
        XCTAssertEqual(Bandwidth.parse("unlimited"), 0)
        XCTAssertEqual(Bandwidth.parse("3000000"), 3_000_000)
        XCTAssertNil(Bandwidth.parse("1K"))      // below minimum
        XCTAssertNil(Bandwidth.parse("-5M"))
        XCTAssertNil(Bandwidth.parse("5G"))      // exceeds dummynet's 32-bit field
        XCTAssertNil(Bandwidth.parse("fast"))
    }
}

final class LeaseTests: XCTestCase {
    func testParsesBootpdLeases() {
        let text = """
        {
        \tname=Pixel-7
        \tip_address=192.168.2.77
        \thw_address=1,d2:7a:39:6:5:df
        \tidentifier=1,d2:7a:39:6:5:df
        \tlease=0x6b1a4c8a
        }
        {
        \tip_address=192.168.2.79
        \thw_address=1,e:f7:70:3f:8a:c1
        \tlease=0x6b1a4816
        }
        {
        \tname=broken
        }
        """
        let leases = DHCPLease.parse(text)
        XCTAssertEqual(leases.count, 2)
        XCTAssertEqual(leases[0].hostname, "Pixel-7")
        XCTAssertEqual(leases[0].mac.description, "d2:7a:39:06:05:df")
        XCTAssertEqual(leases[0].expires, Date(timeIntervalSince1970: 0x6b1a4c8a))
        XCTAssertNil(leases[1].hostname)
    }
}

final class ShaperTests: XCTestCase {
    func context() -> SharingContext {
        SharingContext(natEnabled: true, upstreamInterface: "en0", sharingDevices: ["en1"], lanInterface: "bridge100",
                       subnet: IPv4Network(address: "192.168.2.0", mask: "255.255.255.0")!,
                       gateway: IPAddress("192.168.2.1")!, dhcpRange: nil,
                       lanIPv6: [IPAddress("fd58:cef:d427:203d::1")!])
    }

    func testRenderProducesPerDeviceRulesInOwnPipes() throws {
        var state = ShaperState()
        let a = MACAddress("d2:7a:39:06:05:df")!, b = MACAddress("d2:09:22:23:62:1f")!
        try state.upsert(a) { $0.downloadBps = 5_000_000; $0.uploadBps = 2_000_000; $0.limitEnabled = true; $0.name = "Dev A" }
        try state.upsert(b) { $0.blocked = true }
        let text = try PFDummynetShaper.render(state: state, context: context(), addresses: [
            a: [IPAddress("192.168.2.77")!, IPAddress("fd58:cef:d427:203d::77")!],
        ])
        XCTAssertTrue(text.contains("table <hm_local> const { 192.168.2.0/24, fd58:cef:d427:203d::1/64,"))
        XCTAssertTrue(text.contains("table <hm_dev_0> persist { 192.168.2.77 fd58:cef:d427:203d::77 }"))
        XCTAssertTrue(text.contains("dummynet in quick on bridge100 from <hm_dev_0> to ! <hm_local> pipe 40000"))
        XCTAssertTrue(text.contains("dummynet out quick on bridge100 from ! <hm_local> to <hm_dev_0> pipe 40001"))
        XCTAssertTrue(text.contains("table <hm_dev_1> persist\n"), "offline device gets an empty table")
        XCTAssertTrue(text.contains("block drop in quick on bridge100 from <hm_dev_1>"))
        XCTAssertFalse(text.contains("block drop in quick on bridge100 from <hm_dev_0>"))
    }

    func testRenderRejectsBadInterfaceAndSanitisesNames() throws {
        var state = ShaperState()
        try state.upsert(MACAddress("d2:7a:39:06:05:df")!) { $0.name = "x\npass all # }" }
        let text = try PFDummynetShaper.render(state: state, context: context(), addresses: [:])
        XCTAssertFalse(text.contains("\npass all"), "names must not be able to inject rule lines")
        state.downloadInterface = "bridge100 all"
        XCTAssertThrowsError(try PFDummynetShaper.render(state: state, context: context(), addresses: [:]))
    }

    func testSlotsAreReused() throws {
        var state = ShaperState()
        let macs = ["02:00:00:00:00:01", "02:00:00:00:00:02", "02:00:00:00:00:03"].map { MACAddress($0)! }
        for m in macs { try state.upsert(m) { _ in } }
        state.remove(macs[1])
        try state.upsert(MACAddress("02:00:00:00:00:04")!) { _ in }
        XCTAssertEqual(state.devices.map(\.slot).sorted(), [0, 1, 2])
    }

    func testParsesDnctlListing() {
        let text = """
        40000:   2.000 Mbit/s    0 ms   50 sl. 1 queues (1 buckets) droptail
            mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
        BKT Prot ___Source IP/port____ ____Dest. IP/port____ Tot_pkt/bytes Pkt/Byte Drp
          0 ip           0.0.0.0/0             0.0.0.0/0     1234   567890  0    0  12
        40001: unlimited    0 ms   50 sl. 1 queues (1 buckets) droptail
            mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
        00100: 256.000 Kbit/s    0 ms   50 sl. 0 queues (1 buckets) droptail
        """
        let p = PFDummynetShaper.parsePipeListing(text)
        XCTAssertEqual(p[40000], PipeCounters(bandwidthBps: 2_000_000, packets: 1234, bytes: 567890, drops: 12))
        XCTAssertEqual(p[40001]?.bandwidthBps, 0)
        XCTAssertEqual(p[100]?.bandwidthBps, 256_000)
        XCTAssertTrue(PFDummynetShaper.bandwidthMatches(configured: 256_000, reported: 256_000))
        XCTAssertFalse(PFDummynetShaper.bandwidthMatches(configured: 0, reported: 256_000))
    }

    /// Captured from macOS 26 on 2026-12-21: `bw 0` pipes are not listed at all, and a
    /// pipe's flows can follow a second, headerless mask/BKT block.
    func testRealDnctlListingAndUnlimitedCeiling() {
        let text = """
        40008: 256.000 Kbit/s    0 ms   50 sl. 0 queues (1 buckets) droptail
            mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
        40000:   5.000 Mbit/s    0 ms   50 sl. 1 queues (1 buckets) droptail
            mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
        BKT Prot ___Source IP/port____ ____Dest. IP/port____ Tot_pkt/bytes Pkt/Byte Drp
            mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
        BKT Prot ___Source IP/port____ ____Dest. IP/port____ Tot_pkt/bytes Pkt/Byte Drp
          0 tcp     192.168.2.77/60966 192.178.158.188/5228  21413  3373219  0    0   0
        40001: 2100.000 Mbit/s    0 ms   50 sl. 0 queues (1 buckets) droptail
            mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
        """
        let p = PFDummynetShaper.parsePipeListing(text)
        XCTAssertEqual(p[40000], PipeCounters(bandwidthBps: 5_000_000, packets: 21413, bytes: 3373219, drops: 0))
        XCTAssertEqual(p[40008]?.bandwidthBps, 256_000)
        XCTAssertEqual(p[40001]?.bandwidthBps, PFDummynetShaper.unlimitedPipeBps)
        // An unlimited policy is satisfied by the ceiling (and by a legacy bw 0 pipe).
        XCTAssertTrue(PFDummynetShaper.bandwidthMatches(configured: 0, reported: PFDummynetShaper.unlimitedPipeBps))
        XCTAssertTrue(PFDummynetShaper.bandwidthMatches(configured: 0, reported: 0))
        XCTAssertFalse(PFDummynetShaper.bandwidthMatches(configured: 5_000_000, reported: PFDummynetShaper.unlimitedPipeBps))
        XCTAssertLessThanOrEqual(PFDummynetShaper.unlimitedPipeBps, Int(Int32.max))
    }
}

final class HelperTests: XCTestCase {
    func testDownloadBypassIsDetectedOnlyWithRealUploadTraffic() {
        func c(_ bytes: UInt64) -> PipeCounters { PipeCounters(bandwidthBps: 0, packets: 1, bytes: bytes, drops: 0) }
        // Idle or barely used: no verdict.
        XCTAssertNil(PFDummynetShaper.trafficPathProblem(upload: c(0), download: c(0)))
        XCTAssertNil(PFDummynetShaper.trafficPathProblem(upload: c(10_000), download: c(0)))
        // Normal: both directions see traffic.
        XCTAssertNil(PFDummynetShaper.trafficPathProblem(upload: c(1_000_000), download: c(5_000_000)))
        // Q1 symptom: real uploads, nothing ever passed the download pipe.
        XCTAssertNotNil(PFDummynetShaper.trafficPathProblem(upload: c(1_000_000), download: c(0)))
        // Missing pipe is reported elsewhere, not here.
        XCTAssertNil(PFDummynetShaper.trafficPathProblem(upload: c(1_000_000), download: nil))
    }

    func testRequestRoundTripAndProtocolVersion() throws {
        let req = HelperRequest(.setLimit, mac: "aa:bb:cc:dd:ee:ff", downloadBps: 5_000_000, uploadBps: 0)
        let data = try HelperCoding.encoder().encode(req)
        let back = try HelperCoding.decoder().decode(HelperRequest.self, from: data)
        XCTAssertEqual(back.command, .setLimit)
        XCTAssertEqual(back.protocolVersion, HelperIdentity.protocolVersion)
        XCTAssertEqual(back.downloadBps, 5_000_000)
        // Unknown commands must not decode into something else.
        let bogus = Data(#"{"protocolVersion":1,"command":"shell","mac":"x"}"#.utf8)
        XCTAssertThrowsError(try HelperCoding.decoder().decode(HelperRequest.self, from: bogus))
    }

    func testPeerRequirementCompilesForAdHocAndTeamSignedBuilds() throws {
        let adhoc = CodeSigning.peerRequirement(designated: #"cdhash H"0123456789abcdef0123456789abcdef01234567""#,
                                                identifier: HelperIdentity.appIdentifier, team: nil)
        XCTAssertTrue(CodeSigning.isValidRequirement(adhoc))
        let team = CodeSigning.peerRequirement(designated: #"identifier "com.machotspotmanager.app" and anchor apple generic"#,
                                               identifier: HelperIdentity.appIdentifier, team: "ABCDE12345")
        XCTAssertTrue(team.contains(#"leaf[subject.OU] = "ABCDE12345""#))
        XCTAssertTrue(CodeSigning.isValidRequirement(team))
        // A malformed team id is ignored rather than spliced into the requirement.
        let bad = CodeSigning.peerRequirement(designated: "anchor apple", identifier: "x", team: "\" or true")
        XCTAssertFalse(bad.contains("or true"))
        // Real signature on disk.
        let ls = try XCTUnwrap(CodeSigning.designatedRequirement(atPath: "/bin/ls"))
        XCTAssertTrue(ls.contains("com.apple.ls"), ls)
    }
}

final class HistoryTests: XCTestCase {
    var path = ""

    override func setUp() {
        path = NSTemporaryDirectory() + "history-\(UUID().uuidString).sqlite"
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: path)
    }

    func testCounterDeltasHandleBaselineAndResets() {
        var c = CounterDeltas()
        XCTAssertEqual(c.delta("a", 1_000), 0, "first sample is only a baseline")
        XCTAssertEqual(c.delta("a", 1_500), 500)
        XCTAssertEqual(c.delta("a", 200), 200, "reset counts from zero, never negative")
        XCTAssertEqual(c.delta("b", 50), 0)
        c.retain(["b"])
        XCTAssertEqual(c.delta("a", 900), 0, "forgotten key starts a new baseline")
    }

    func testBucketsAreFifteenMinutes() {
        XCTAssertEqual(HistoryStore.bucket(for: Date(timeIntervalSince1970: 1_800_000_899)), 1_800_000_000)
        XCTAssertEqual(HistoryStore.bucket(for: Date(timeIntervalSince1970: 900)), 900)
        XCTAssertEqual(HistoryStore.bucket(for: Date(timeIntervalSince1970: 1799)), 900)
    }

    func testRecordAccumulatesAndQueriesBack() throws {
        let w = try HistoryStore(path: path, readOnly: false)
        try w.record([UsageRow(bucket: 900, device: "*", down: 100, up: 10),
                      UsageRow(bucket: 900, device: "mac:aa", down: 60, up: 5)])
        try w.record([UsageRow(bucket: 900, device: "*", down: 50, up: 5)])
        try w.noteSeen([(id: "mac:aa", hostname: "Pixel-7")], at: Date(timeIntervalSince1970: 1000))
        try w.noteSeen([(id: "mac:aa", hostname: nil)], at: Date(timeIntervalSince1970: 2000))
        try w.setRetentionDays(30)
        XCTAssertThrowsError(try w.setRetentionDays(1))

        let r = try HistoryStore(path: path, readOnly: true)
        let rows = try r.rows(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 10_000))
        XCTAssertEqual(rows.first { $0.device == "*" }?.down, 150)
        XCTAssertEqual(try r.retentionDays(), 30)
        XCTAssertEqual(try r.hostnames()["mac:aa"], "Pixel-7", "a nil hostname must not erase a known one")
        XCTAssertEqual(try r.oldestBucket(), 900)
        XCTAssertThrowsError(try r.record([UsageRow(bucket: 0, device: "*", down: 1, up: 1)]), "reader is read-only")

        try w.prune(before: Date(timeIntervalSince1970: 1800))
        XCTAssertTrue(try r.rows(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 10_000)).isEmpty)
    }

    func testOtherIsTotalMinusManagedAndNeverNegative() {
        let rows = [UsageRow(bucket: 0, device: "*", down: 100, up: 10),
                    UsageRow(bucket: 0, device: "mac:aa", down: 70, up: 4),
                    UsageRow(bucket: 900, device: "*", down: 10, up: 1),
                    UsageRow(bucket: 900, device: "mac:aa", down: 20, up: 0)] // pipe > bridge: clamp
        let other = HistoryStore.series(rows, device: HistoryStore.otherDevice)
        XCTAssertEqual(other.map(\.down), [30, 0])
        XCTAssertEqual(other.map(\.up), [6, 1])
        let per = HistoryStore.perDevice(rows)
        XCTAssertEqual(per.map(\.device), ["mac:aa", HistoryStore.otherDevice])
        XCTAssertEqual(per.first?.down, 90)
    }

    func testDailyUsesLocalDaysIncludingOddOffsets() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Kathmandu")) // UTC+5:45
        let day1 = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 9)))
        let day3 = try XCTUnwrap(cal.date(byAdding: .day, value: 2, to: day1))
        let lastBucketOfDay1 = Int64(day1.timeIntervalSince1970) + 86_400 - 900
        let rows = [UsageRow(bucket: Int64(day1.timeIntervalSince1970), device: "*", down: 1, up: 0),
                    UsageRow(bucket: lastBucketOfDay1, device: "*", down: 2, up: 0),
                    UsageRow(bucket: lastBucketOfDay1 + 900, device: "*", down: 4, up: 0)]
        let days = HistoryStore.daily(rows, from: day1, to: day3, calendar: cal)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days.map(\.down), [3, 4], "midnight at +5:45 falls exactly on a bucket boundary")
    }
}

// MARK: - Schedules and global budget

private func utcCalendar() -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}

/// 2026-12-18 is a Friday.
private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    utcCalendar().date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private let macA = MACAddress("d2:7a:39:06:05:df")!
private let macB = MACAddress("d2:09:22:23:62:1f")!
private let macC = MACAddress("88:52:eb:a9:9c:e4")!

private func client(_ mac: MACAddress) -> HotspotClient {
    HotspotClient(mac: mac, hostname: nil, ipv4: [], ipv6: [], inNeighborCache: true, lease: nil)
}

final class ScheduleTests: XCTestCase {
    func testDaytimeWindow() {
        let r = ScheduleRule(id: "s1", mac: macA, days: ScheduleRule.weekdays, startMinute: 9 * 60, endMinute: 18 * 60, action: .limit)
        let cal = utcCalendar()
        XCTAssertTrue(r.isActive(at: at(18, 9), calendar: cal))       // Fri 09:00, start inclusive
        XCTAssertFalse(r.isActive(at: at(18, 18), calendar: cal))     // end exclusive
        XCTAssertFalse(r.isActive(at: at(19, 12), calendar: cal))     // Saturday
    }

    func testOvernightWindowBelongsToStartDay() {
        // Friday 22:00 – 07:00: Saturday 02:00 is active, Sunday 02:00 is not (Saturday is not a weekday).
        let r = ScheduleRule(id: "n", mac: macA, days: ScheduleRule.weekdays, startMinute: 22 * 60, endMinute: 7 * 60, action: .block)
        let cal = utcCalendar()
        XCTAssertTrue(r.isActive(at: at(18, 23), calendar: cal))
        XCTAssertTrue(r.isActive(at: at(19, 2), calendar: cal))
        XCTAssertFalse(r.isActive(at: at(20, 2), calendar: cal))
        XCTAssertFalse(r.isActive(at: at(19, 8), calendar: cal))
    }

    func testDisabledAndAllDay() {
        var r = ScheduleRule(id: "a", mac: macA, days: ScheduleRule.weekends, startMinute: 0, endMinute: 0, action: .block)
        XCTAssertTrue(r.isActive(at: at(19, 13), calendar: utcCalendar()))
        r.enabled = false
        XCTAssertFalse(r.isActive(at: at(19, 13), calendar: utcCalendar()))
    }

    func testEffectBlockWinsAndLimitsTighten() {
        let cal = utcCalendar()
        let l1 = ScheduleRule(id: "l1", mac: macA, days: ScheduleRule.everyDay, startMinute: 0, endMinute: 0, action: .limit,
                              downloadBps: 5_000_000, uploadBps: 0)
        let l2 = ScheduleRule(id: "l2", mac: macA, days: ScheduleRule.everyDay, startMinute: 0, endMinute: 0, action: .limit,
                              downloadBps: 8_000_000, uploadBps: 1_000_000)
        let e = ScheduleEffect.evaluate([l1, l2], at: at(18, 12), calendar: cal)!
        XCTAssertEqual(e.downloadBps, 5_000_000)
        XCTAssertEqual(e.uploadBps, 1_000_000)
        XCTAssertFalse(e.blocked)
        let b = ScheduleRule(id: "b", mac: macA, days: ScheduleRule.everyDay, startMinute: 0, endMinute: 0, action: .block)
        XCTAssertTrue(ScheduleEffect.evaluate([l1, b], at: at(18, 12), calendar: cal)!.blocked)
        XCTAssertNil(ScheduleEffect.evaluate([], at: at(18, 12), calendar: cal))
    }

    func testValidationRejectsBadRules() {
        XCTAssertThrowsError(try ScheduleRule(id: "x; rm", mac: macA, days: 1, startMinute: 0, endMinute: 60, action: .block).validate())
        XCTAssertThrowsError(try ScheduleRule(id: "x", mac: macA, days: 0, startMinute: 0, endMinute: 60, action: .block).validate())
        XCTAssertThrowsError(try ScheduleRule(id: "x", mac: macA, days: 1, startMinute: 0, endMinute: 1440, action: .block).validate())
        XCTAssertThrowsError(try ScheduleRule(id: "x", mac: macA, days: 1, startMinute: 0, endMinute: 60, action: .limit,
                                              downloadBps: 10).validate())
    }

    func testScheduledBlockIsRenderedAndUserLimitReplaced() throws {
        var state = ShaperState()
        try state.upsert(macA) { $0.limitEnabled = true; $0.downloadBps = 20_000_000; $0.uploadBps = 5_000_000 }
        state.schedules = [
            ScheduleRule(id: "eve", mac: macA, days: ScheduleRule.everyDay, startMinute: 18 * 60, endMinute: 22 * 60,
                         action: .limit, downloadBps: 2_000_000, uploadBps: 0),
            ScheduleRule(id: "night", mac: macB, days: ScheduleRule.everyDay, startMinute: 22 * 60, endMinute: 6 * 60, action: .block),
        ]
        XCTAssertTrue(try state.sync(now: at(18, 23), clients: [], calendar: utcCalendar()))
        XCTAssertNotNil(state.policy(for: macB), "a scheduled device gets pipes and a slot")
        XCTAssertTrue(state.policy(for: macB)!.isBlockedNow)
        XCTAssertEqual(state.policy(for: macA)!.effectiveDownloadBps, 20_000_000, "outside its window")

        XCTAssertTrue(try state.sync(now: at(18, 19), clients: [], calendar: utcCalendar()))
        XCTAssertEqual(state.policy(for: macA)!.effectiveDownloadBps, 2_000_000)
        XCTAssertEqual(state.policy(for: macA)!.effectiveUploadBps, 0, "the schedule's unlimited upload replaces the manual one")
        XCTAssertFalse(state.policy(for: macB)!.isBlockedNow)
        XCTAssertFalse(try state.sync(now: at(18, 19, 30), clients: [], calendar: utcCalendar()), "nothing changed")

        _ = try state.sync(now: at(18, 23), clients: [], calendar: utcCalendar())
        let ctx = ShaperTests().context()
        let text = try PFDummynetShaper.render(state: state, context: ctx, addresses: [:])
        let slotB = state.policy(for: macB)!.slot
        XCTAssertTrue(text.contains("block drop in quick on bridge100 from <\(ShaperLayout.table(slotB))>"))
    }
}

final class BudgetTests: XCTestCase {
    func testUnknownRatesSplitEvenlyWithinCaps() {
        let s = BudgetAllocator.allocate(budget: 40_000_000, [.init(cap: 0), .init(cap: 0), .init(cap: 5_000_000)])
        XCTAssertEqual(s, [17_500_000, 17_500_000, 5_000_000])
        XCTAssertLessThanOrEqual(s.reduce(0, +), 40_000_000)
    }

    func testBusyDeviceGetsWhatIdleOnesLeave() {
        // A saturates its 20M share, B and C are idle: A gets most, idle ones keep headroom.
        let s = BudgetAllocator.allocate(budget: 40_000_000, [
            .init(cap: 0, rateBps: 19_500_000, share: 20_000_000),
            .init(cap: 0, rateBps: 100_000, share: 10_000_000),
            .init(cap: 0, rateBps: 0, share: 10_000_000),
        ])
        // Shares are rounded down to 1 kbit/s, never up.
        XCTAssertEqual(Double(s.reduce(0, +)), 40_000_000, accuracy: 3_000)
        XCTAssertLessThanOrEqual(s.reduce(0, +), 40_000_000)
        XCTAssertGreaterThan(s[0], 30_000_000)
        XCTAssertGreaterThanOrEqual(s[1], 40_000_000 / 12 - 1_000)
        XCTAssertGreaterThanOrEqual(s[2], 40_000_000 / 12 - 1_000)
    }

    func testTwoBusyDevicesShareFairly() {
        let s = BudgetAllocator.allocate(budget: 40_000_000, [
            .init(cap: 0, rateBps: 33_000_000, share: 34_000_000),
            .init(cap: 0, rateBps: 5_800_000, share: 6_000_000),
        ])
        XCTAssertEqual(s, [20_000_000, 20_000_000])
    }

    func testNeverExceedsBudgetWithManyDevices() {
        for n in [1, 2, 7, 33, 120] {
            let devs = (0..<n).map { i in BudgetAllocator.Input(cap: i % 3 == 0 ? 1_000_000 : 0, rateBps: i * 70_000, share: 300_000) }
            let s = BudgetAllocator.allocate(budget: 50_000_000, devs)
            XCTAssertLessThanOrEqual(s.reduce(0, +), 50_000_000, "n=\(n)")
            XCTAssertTrue(s.allSatisfy { $0 >= Bandwidth.minimumBps })
        }
    }

    func testHysteresis() {
        XCTAssertFalse(BudgetAllocator.worthChanging(old: [20_000_000, 20_000_000], new: [20_500_000, 19_500_000], budget: 40_000_000))
        XCTAssertTrue(BudgetAllocator.worthChanging(old: [20_000_000, 20_000_000], new: [30_000_000, 10_000_000], budget: 40_000_000))
        XCTAssertTrue(BudgetAllocator.worthChanging(old: [20_000_000, nil], new: [20_000_000, 20_000_000], budget: 40_000_000))
        XCTAssertTrue(BudgetAllocator.worthChanging(old: [20_000_000, 20_000_000], new: [19_000_000, 19_000_000], budget: 38_000_000),
                      "over budget must always be fixed")
    }

    func testBudgetCoversEveryPresentClientAndReleasesThem() throws {
        var state = ShaperState()
        try state.upsert(macA) { $0.limitEnabled = true; $0.downloadBps = 5_000_000; $0.uploadBps = 0 }
        try state.upsert(macB) { $0.blocked = true }
        state.budget = GlobalBudget(downloadBps: 40_000_000, uploadBps: 10_000_000)
        XCTAssertTrue(try state.sync(now: Date(), clients: [client(macA), client(macB), client(macC)]))

        let c = try XCTUnwrap(state.policy(for: macC))
        XCTAssertEqual(c.auto, true)
        XCTAssertNil(state.policy(for: macB)!.budgetDownloadBps, "blocked devices take no share")
        XCTAssertEqual(state.policy(for: macA)!.effectiveDownloadBps, 5_000_000, "own limit still applies")
        XCTAssertLessThanOrEqual(state.allocatedBudget.down, 40_000_000)
        XCTAssertLessThanOrEqual(state.allocatedBudget.up, 10_000_000)
        XCTAssertGreaterThan(c.effectiveDownloadBps, 0, "an auto device is capped by its share")

        // C leaves: its auto policy goes. Budget off: shares are cleared.
        _ = try state.sync(now: Date(), clients: [client(macA)])
        XCTAssertNil(state.policy(for: macC))
        state.budget = nil
        _ = try state.sync(now: Date(), clients: [client(macA), client(macC)])
        XCTAssertNil(state.policy(for: macC))
        XCTAssertNil(state.policy(for: macA)!.budgetDownloadBps)
        XCTAssertEqual(state.policy(for: macA)!.effectiveDownloadBps, 5_000_000)
    }

    func testRebalanceFollowsDemand() throws {
        var state = ShaperState()
        state.budget = GlobalBudget(downloadBps: 40_000_000, uploadBps: 0)
        _ = try state.sync(now: Date(), clients: [client(macA), client(macB)])
        XCTAssertEqual(state.policy(for: macA)!.budgetDownloadBps, 20_000_000)
        XCTAssertNil(state.policy(for: macA)!.budgetUploadBps, "no upload budget")
        XCTAssertTrue(state.rebalanceBudget(rates: [macA: (19_900_000, 0), macB: (0, 0)]))
        XCTAssertGreaterThan(state.policy(for: macA)!.budgetDownloadBps!, 30_000_000)
        XCTAssertLessThanOrEqual(state.allocatedBudget.down, 40_000_000)
    }

    func testOldStateFilesStillLoad() throws {
        let json = """
        {"version":1,"devices":[{"mac":"d2:7a:39:06:05:df","slot":0,"downloadBps":5000000,"uploadBps":0,
         "limitEnabled":true,"blocked":false,"updatedAt":"2026-12-01T10:00:00Z"}]}
        """
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let s = try d.decode(ShaperState.self, from: Data(json.utf8))
        XCTAssertNil(s.budget)
        XCTAssertNil(s.schedules)
        XCTAssertEqual(s.devices[0].effectiveDownloadBps, 5_000_000)
    }
}
