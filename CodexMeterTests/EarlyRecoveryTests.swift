import XCTest
@testable import CodexMeter

final class EarlyRecoveryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_793_000_000)
    private func payload(_ used: Int, minutes: Int = 300, reset: Int = 3600) -> RateLimitWindowPayload {
        RateLimitWindowPayload(usedPercent: used, windowDurationMins: minutes,
                              resetsAt: Int(start.timeIntervalSince1970) + reset)
    }
    private func observation(_ used: Int, minutes: Int = 300, reset: Int = 3600) -> RateLimitSnapshot {
        RateLimitSnapshot(primary: payload(used, minutes: minutes, reset: reset), secondary: nil)
    }

    func testRecordsEarlyRestorationAndPreservesObservationInterval() throws {
        var tracker = EarlyRecoveryTracker()
        XCTAssertTrue(tracker.observe(observation(28), at: start, complete: true).isEmpty)
        let record = try XCTUnwrap(tracker.observe(observation(0, reset: 8000), at: start.addingTimeInterval(60), complete: true).first)
        XCTAssertEqual(record.kind, .fiveHours)
        XCTAssertEqual(record.previousRemainingPercent, 72)
        XCTAssertEqual(record.previousObservedAt, start)
        XCTAssertEqual(record.observedAt, start.addingTimeInterval(60))
        XCTAssertEqual(record.scheduledResetAt, start.addingTimeInterval(3600))
        XCTAssertTrue(record.isValid)
    }

    func testWeeklyAndRepeatedReadDeduplication() {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(19, minutes: 10080), at: start, complete: true)
        let recovered = observation(0, minutes: 10080)
        XCTAssertEqual(tracker.observe(recovered, at: start.addingTimeInterval(60), complete: true).first?.kind, .weekly)
        XCTAssertTrue(tracker.observe(recovered, at: start.addingTimeInterval(120), complete: true).isEmpty)
        _ = tracker.observe(observation(2, minutes: 10080), at: start.addingTimeInterval(180), complete: true)
        XCTAssertEqual(tracker.observe(recovered, at: start.addingTimeInterval(240), complete: true).count, 1)
    }

    func testNormalDeadlineFirstReadAndPartialRestorationDoNotRecord() {
        var tracker = EarlyRecoveryTracker()
        XCTAssertTrue(tracker.observe(observation(0), at: start, complete: true).isEmpty)
        _ = tracker.observe(observation(20), at: start.addingTimeInterval(60), complete: true)
        XCTAssertTrue(tracker.observe(observation(10), at: start.addingTimeInterval(120), complete: true).isEmpty)
        XCTAssertTrue(tracker.observe(observation(0, reset: 8000), at: start.addingTimeInterval(3600), complete: true).isEmpty)
    }

    func testEarlyNewWindowIsRecordedAfterUsageResumes() throws {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(42), at: start, complete: true)
        let now = start.addingTimeInterval(120)
        let record = try XCTUnwrap(tracker.observe(observation(2, reset: 18_060), at: now, complete: true).first)
        XCTAssertEqual(record.observedAt, now)
        XCTAssertEqual(record.previousRemainingPercent, 58)
        XCTAssertEqual(record.remainingAfterRecovery, 98)
        XCTAssertTrue(record.isValid)
        XCTAssertTrue(tracker.observe(observation(2, reset: 18_060), at: now.addingTimeInterval(1), complete: true).isEmpty)
    }

    func testMovingDeadlineWithoutAStartBetweenReadsDoesNotCount() {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(42), at: start, complete: true)
        XCTAssertTrue(tracker.observe(observation(2, reset: 17_999), at: start.addingTimeInterval(120), complete: true).isEmpty)
        XCTAssertTrue(tracker.observe(observation(1, reset: 18_300), at: start.addingTimeInterval(180), complete: true).isEmpty)
    }

    func testSparseEventsDoNotInventOtherWindowObservations() {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(RateLimitSnapshot(primary: payload(20), secondary: payload(30, minutes: 10080)), at: start, complete: true)
        XCTAssertEqual(tracker.observe(observation(0), at: start.addingTimeInterval(60), complete: false).map(\.kind), [.fiveHours])
        XCTAssertEqual(tracker.observe(observation(0, minutes: 10080), at: start.addingTimeInterval(120), complete: false).map(\.kind), [.weekly])
    }

    func testMissingCompleteWindowAndConnectionResetClearBaselines() {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(20), at: start, complete: true)
        _ = tracker.observe(RateLimitSnapshot(primary: nil, secondary: nil), at: start.addingTimeInterval(20), complete: true)
        XCTAssertTrue(tracker.observe(observation(0), at: start.addingTimeInterval(60), complete: true).isEmpty)
        _ = tracker.observe(observation(20), at: start.addingTimeInterval(120), complete: true)
        tracker.reset()
        XCTAssertTrue(tracker.observe(observation(0), at: start.addingTimeInterval(180), complete: true).isEmpty)
    }

    func testInvalidRawPercentUnknownWindowAndMissingPreviousDeadlineNeverRecord() {
        for bad in [-1, 101] {
            var tracker = EarlyRecoveryTracker()
            _ = tracker.observe(observation(20), at: start, complete: true)
            XCTAssertTrue(tracker.observe(observation(bad), at: start.addingTimeInterval(60), complete: true).isEmpty)
            XCTAssertTrue(tracker.observe(observation(0), at: start.addingTimeInterval(120), complete: true).isEmpty)
        }
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(20, minutes: 600), at: start, complete: true)
        XCTAssertTrue(tracker.observe(observation(0, minutes: 600), at: start.addingTimeInterval(60), complete: true).isEmpty)
        let missing = RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 20, windowDurationMins: 300, resetsAt: nil), secondary: nil)
        _ = tracker.observe(missing, at: start.addingTimeInterval(120), complete: true)
        XCTAssertTrue(tracker.observe(observation(0), at: start.addingTimeInterval(180), complete: true).isEmpty)
    }

    func testOutOfOrderObservationsCannotCreateOrReplaceABaseline() {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(20), at: start, complete: true)
        XCTAssertTrue(tracker.observe(observation(0), at: start, complete: true).isEmpty)
        XCTAssertTrue(tracker.observe(observation(0), at: start.addingTimeInterval(-1), complete: true).isEmpty)
        XCTAssertEqual(tracker.observe(observation(0), at: start.addingTimeInterval(60), complete: true).count, 1)
    }

    func testAmbiguousDuplicateWindowAndExpiredNewDeadlineDoNotCreateARecord() {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(20), at: start, complete: true)
        let duplicate = RateLimitSnapshot(primary: payload(0), secondary: payload(0))
        XCTAssertTrue(tracker.observe(duplicate, at: start.addingTimeInterval(60), complete: true).isEmpty)
        XCTAssertTrue(tracker.observe(observation(0), at: start.addingTimeInterval(120), complete: true).isEmpty)
        _ = tracker.observe(observation(20), at: start.addingTimeInterval(180), complete: true)
        XCTAssertTrue(tracker.observe(observation(0, reset: 200), at: start.addingTimeInterval(240), complete: true).isEmpty)
    }

    func testHistoryAndLatestDatesPersistWithoutRecordingCachedData() throws {
        var tracker = EarlyRecoveryTracker()
        _ = tracker.observe(observation(20), at: start, complete: true)
        let records = tracker.observe(observation(0), at: start.addingTimeInterval(60), complete: true)
        let name = "EarlyRecoveryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        CacheService(defaults: defaults).save(earlyRecoveries: records)
        XCTAssertEqual(CacheService(defaults: defaults).loadEarlyRecoveries(), records)
        let summary = EarlyRecoverySummary.make(records: records)
        XCTAssertEqual(summary?.fiveHour, records.first?.observedAt)
        XCTAssertNil(summary?.weekly)
        var restarted = EarlyRecoveryTracker()
        XCTAssertTrue(restarted.observe(observation(0), at: start.addingTimeInterval(120), complete: true).isEmpty)
        defaults.set(Data("broken".utf8), forKey: "codexMeter.earlyRecoveryRecords.v1")
        XCTAssertTrue(CacheService(defaults: defaults).loadEarlyRecoveries().isEmpty)
    }

    func testHistoryLimitAndLegacyExportCompatibility() throws {
        let records = (0..<210).map { index in
            EarlyRecoveryRecord(kind: .fiveHours, observedAt: start.addingTimeInterval(Double(index + 1)),
                                previousObservedAt: start, previousRemainingPercent: 72,
                                scheduledResetAt: start.addingTimeInterval(3600))
        }
        let cleaned = EarlyRecoveryRecord.sanitized(records + [records[0]])
        XCTAssertEqual(cleaned.count, 200)
        XCTAssertEqual(cleaned.first?.observedAt, records.last?.observedAt)
        var snapshot = UsageSnapshot.from(rateLimitSnapshot: observation(0), fullResetAvailableCount: nil, date: start)
        let previous = ScriptableExportFingerprint(snapshot: snapshot, sourceStatus: .connected)
        snapshot.lastEarlyRecovery = EarlyRecoverySummary.make(records: records)
        XCTAssertNotEqual(previous, ScriptableExportFingerprint(snapshot: snapshot, sourceStatus: .connected))
        let payload = ScriptableUsageSnapshot(snapshot: snapshot, sourceStatus: .connected)
        let data = try ScriptableJSONCoding.encoder().encode(payload)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let summaryObject = try XCTUnwrap(encoded["lastEarlyRecovery"] as? [String: Any])
        XCTAssertTrue(summaryObject["weekly"] is NSNull)
        XCTAssertTrue((summaryObject["fiveHour"] as? String)?.hasSuffix("Z") == true)
        XCTAssertEqual(try ScriptableJSONCoding.decoder().decode(ScriptableUsageSnapshot.self, from: data).lastEarlyRecovery, snapshot.lastEarlyRecovery)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).filter { $0.key != "lastEarlyRecovery" }
        XCTAssertNil(try ScriptableJSONCoding.decoder().decode(ScriptableUsageSnapshot.self, from: JSONSerialization.data(withJSONObject: object)).lastEarlyRecovery)
    }

    func testGapRequiresUnexpiredGiftAndCountDrop() throws {
        let now = start.addingTimeInterval(90)
        for (expiry, count, expected) in [(60, 0, false), (3600, 1, false), (3600, 0, true)] {
            var old = UsageSnapshot.from(rateLimitSnapshot: observation(41), fullResetAvailableCount: 1, date: start)
            old.fullResetCredits = [.init(grantedAt: 1, expiresAt: Int(start.timeIntervalSince1970) + expiry,
                                         status: "available", resetType: "codexRateLimits")]
            var tracker = EarlyRecoveryTracker()
            tracker.resume(from: old, count: count, at: now)
            let records = tracker.observe(observation(0), at: now, complete: true)
            XCTAssertEqual(!records.isEmpty, expected)
            if expected {
                XCTAssertEqual(records.first?.previousObservedAt, start)
                XCTAssertEqual(EarlyRecoverySummary.make(records: records)?.acrossGap, true)
            }
        }
    }

    func testOnlyUpdatedWindowGetsNewTime() {
        let both = RateLimitSnapshot(primary: payload(10), secondary: payload(30, minutes: 10080))
        var old = UsageSnapshot.from(rateLimitSnapshot: both, fullResetAvailableCount: nil, date: start)
        let later = start.addingTimeInterval(600)
        old.mergeSparse(observation(12), at: later)
        old.lastSuccessfulSync = later
        let export = ScriptableUsageSnapshot(snapshot: old, sourceStatus: .connected, exportedAt: later)
        XCTAssertEqual(export.fiveHour?.syncedAt, later)
        XCTAssertEqual(export.weekly?.syncedAt, start)
        XCTAssertEqual(old.oldestQuotaSync, start)
    }

    func testMalformedWindowCannotReplaceGoodQuotaOrTimestamp() {
        let both = RateLimitSnapshot(primary: payload(30), secondary: payload(20, minutes: 10080))
        var old = UsageSnapshot.from(rateLimitSnapshot: both, fullResetAvailableCount: nil, date: start)
        let mixed = RateLimitSnapshot(primary: payload(40), secondary: payload(-1, minutes: 10080))
        old.mergeSparse(mixed, at: start.addingTimeInterval(10))
        XCTAssertEqual(old.fiveHours?.usedPercent, 40)
        XCTAssertEqual(old.weekly?.usedPercent, 20)
        XCTAssertEqual(old.weeklySync, start)
        XCTAssertNil(UsageSnapshot.from(rateLimitSnapshot: observation(101), fullResetAvailableCount: nil).fiveHours)
        let ambiguous = RateLimitSnapshot(primary: payload(1), secondary: payload(90))
        XCTAssertNil(UsageSnapshot.from(rateLimitSnapshot: ambiguous, fullResetAvailableCount: nil).fiveHours)
    }
}
