import XCTest
@testable import CodexMeter

final class UsageLogicTests: XCTestCase {
    func testGiftExpiryColorsUseLocalTodayThenRemainingTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-29T23:50:00+08:00"))
        func tier(after seconds: Int?) -> RateLimitResetCredit.ExpiryUrgency {
            let expiry = seconds.map { Int(now.timeIntervalSince1970) + $0 }
            return RateLimitResetCredit(grantedAt: 0, expiresAt: expiry, status: "available", resetType: "codexRateLimits")
                .expiryUrgency(now: now, calendar: calendar)
        }
        XCTAssertEqual(tier(after: 0), .expired)
        XCTAssertEqual(tier(after: 599), .today)
        XCTAssertEqual(tier(after: 600), .withinThreeDays)
        XCTAssertEqual(tier(after: 3 * 86400), .withinThreeDays)
        XCTAssertEqual(tier(after: 3 * 86400 + 1), .withinWeek)
        XCTAssertEqual(tier(after: 7 * 86400), .withinWeek)
        XCTAssertEqual(tier(after: 7 * 86400 + 1), .normal)
        XCTAssertEqual(tier(after: nil), .normal)
    }

    func testMenuBarDistinguishesUsedFromRemainingAcrossTextModes() {
        let snapshot = UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(
            primary: RateLimitWindowPayload(usedPercent: 2, windowDurationMins: 300, resetsAt: nil),
            secondary: RateLimitWindowPayload(usedPercent: 31, windowDurationMins: 10080, resetsAt: nil)),
            fullResetAvailableCount: nil)
        for (mode, remaining, used) in [
            ("both", "C 98% · W 69%", "已用 C 2% · W 31%"),
            ("codex", "Codex 98%", "已用 Codex 2%"),
            ("numbers", "98% / 69%", "已用 2% / 31%"),
            ("icon", "", "")
        ] {
            XCTAssertEqual(MenuBarLabelFormatter.title(snapshot: snapshot, displayMode: mode, displayUsedPercent: false), remaining)
            XCTAssertEqual(MenuBarLabelFormatter.title(snapshot: snapshot, displayMode: mode, displayUsedPercent: true), used)
        }
        var single = snapshot
        single.fiveHours = nil
        XCTAssertEqual(MenuBarLabelFormatter.title(snapshot: single, displayMode: "both", displayUsedPercent: false), "W 69%")
        XCTAssertEqual(MenuBarLabelFormatter.title(snapshot: single, displayMode: "both", displayUsedPercent: true), "已用 W 31%")
        XCTAssertEqual(MenuBarLabelFormatter.title(snapshot: nil, displayMode: "both", displayUsedPercent: false), "Codex …")
    }

    func testExpiredCountdownWaitsForRealUpdate() {
        let date = Date(timeIntervalSince1970: 1000)
        let window = UsageWindow(usedPercent: 80, durationMinutes: 300, resetsAt: date)
        XCTAssertEqual(window.remainingText(now: date), "等待更新")
        XCTAssertEqual(window.remainingText(now: date.addingTimeInterval(60)), "等待更新")
        XCTAssertEqual(window.remainingText(now: date.addingTimeInterval(-30)), "30秒后")
    }

    func testResetCreditsSortByExpiryAndWarnOnlyBeforeExpiry() {
        let early = RateLimitResetCredit(grantedAt: 50, expiresAt: 2000, status: "available", resetType: "codexRateLimits")
        let late = RateLimitResetCredit(grantedAt: 40, expiresAt: 4000, status: "available", resetType: "codexRateLimits")
        let noExpiry = RateLimitResetCredit(grantedAt: 30, expiresAt: nil, status: "available", resetType: "codexRateLimits")
        let used = RateLimitResetCredit(grantedAt: 20, expiresAt: 1000, status: "redeemed", resetType: "codexRateLimits")
        var snapshot = UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(primary: nil, secondary: nil), fullResetAvailableCount: 3)
        snapshot.fullResetCredits = [noExpiry, late, used, early]
        XCTAssertEqual(snapshot.sortedAvailableResetCredits, [early, late, noExpiry])
        XCTAssertTrue(early.isExpiringSoon(now: Date(timeIntervalSince1970: 1000)))
        XCTAssertFalse(early.isExpiringSoon(now: Date(timeIntervalSince1970: 2000)))
        XCTAssertFalse(early.isExpiringSoon(now: Date(timeIntervalSince1970: -300000)))
        XCTAssertFalse(noExpiry.isExpiringSoon())
        XCTAssertFalse(used.isExpiringSoon(now: Date(timeIntervalSince1970: 900)))
        XCTAssertEqual(early.expiryText(now: Date(timeIntervalSince1970: 2000)), "已到期，等待更新")
    }

    func testResetExpiryNotificationDedupePersistsAcrossCacheInstances() throws {
        let name = "CodexMeterExpiryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let cache = CacheService(defaults: defaults)
        XCTAssertFalse(cache.hasDeliveredResetExpiry("credit-a"))
        cache.markResetExpiryDelivered("credit-a")
        XCTAssertTrue(CacheService(defaults: defaults).hasDeliveredResetExpiry("credit-a"))
        XCTAssertFalse(cache.hasDeliveredResetExpiry("credit-b"))
    }

    func testGiftedResetCreditDatesAndLegacyResponses() throws {
        let data = Data(#"{"availableCount":2,"credits":[{"id":"ignored","grantedAt":1790108178,"expiresAt":1792700178,"status":"available","resetType":"codexRateLimits"}]}"#.utf8)
        let credits = try JSONDecoder().decode(RateLimitResetCredits.self, from: data)
        XCTAssertEqual(credits.availableCount, 2)
        XCTAssertEqual(credits.credits?.first?.grantedDate, Date(timeIntervalSince1970: 1790108178))
        XCTAssertEqual(credits.credits?.first?.expiryDate, Date(timeIntervalSince1970: 1792700178))
        let legacy = try JSONDecoder().decode(RateLimitResetCredits.self, from: Data(#"{"availableCount":1}"#.utf8))
        XCTAssertNil(legacy.credits)
        let noExpiry = try JSONDecoder().decode(RateLimitResetCredit.self, from: Data(#"{"grantedAt":1000,"expiresAt":null,"status":"available","resetType":"codexRateLimits"}"#.utf8))
        XCTAssertNil(noExpiry.expiryDate)
    }

    func testCountOnlyResetResponseKeepsClearlyMarkedDatesAndClearsOnCountChange() throws {
        var old = UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(primary: nil, secondary: nil), fullResetAvailableCount: 1)
        let credit = RateLimitResetCredit(grantedAt: 100, expiresAt: 200, status: "available", resetType: "codexRateLimits")
        old.fullResetCredits = [credit]
        var current = old
        current.applyResetCredits(RateLimitResetCredits(availableCount: 1), previous: old)
        XCTAssertEqual(current.fullResetCredits, [credit])
        XCTAssertEqual(current.resetDetailsAreCached, true)
        XCTAssertEqual(ScriptableFullReset.from(current)?.detailsAreCached, true)
        XCTAssertEqual(ScriptableFullReset.from(current)?.credits?.first?.expiresAt, credit.expiryDate)
        let decoded = try JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(current))
        XCTAssertEqual(decoded.resetDetailsAreCached, true)
        current.applyResetCredits(RateLimitResetCredits(availableCount: 2), previous: old)
        XCTAssertNil(current.fullResetCredits)
        XCTAssertNil(current.resetDetailsAreCached)
        current.applyResetCredits(RateLimitResetCredits(availableCount: 0, credits: []), previous: old)
        XCTAssertEqual(current.fullResetCredits, [])
        current.applyResetCredits(RateLimitResetCredits(availableCount: 1, credits: [credit]), previous: decoded)
        XCTAssertNil(current.resetDetailsAreCached)
        XCTAssertEqual(ScriptableFullReset.from(current)?.credits?.first?.expiresAt, credit.expiryDate)
        current.applyResetCredits(nil, previous: old)
        XCTAssertNil(current.fullResetAvailableCount)
        XCTAssertNil(current.fullResetCredits)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object.removeValue(forKey: "resetDetailsAreCached")
        XCTAssertNil(try JSONDecoder().decode(UsageSnapshot.self, from: JSONSerialization.data(withJSONObject: object)).resetDetailsAreCached)
    }

    func testGiftedResetDatesSurviveCacheAndSparseUpdates() throws {
        var snapshot = UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(primary: nil, secondary: nil), fullResetAvailableCount: 1)
        snapshot.fullResetCredits = [RateLimitResetCredit(grantedAt: 1000, expiresAt: 2000, status: "available", resetType: "codexRateLimits")]
        let data = try JSONEncoder().encode(snapshot)
        XCTAssertEqual(try JSONDecoder().decode(UsageSnapshot.self, from: data), snapshot)
        snapshot.mergeSparse(RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 5, windowDurationMins: 300, resetsAt: 3000), secondary: nil))
        XCTAssertEqual(snapshot.fullResetCredits?.first?.grantedAt, 1000)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "fullResetCredits")
        let oldData = try JSONSerialization.data(withJSONObject: legacy)
        XCTAssertNil(try JSONDecoder().decode(UsageSnapshot.self, from: oldData).fullResetCredits)
    }

    func testClassifiesKnownWindowsWithTolerance() {
        XCTAssertEqual(UsageWindowKind.classify(durationMinutes: 300), .fiveHours)
        XCTAssertEqual(UsageWindowKind.classify(durationMinutes: 10_080), .weekly)
        XCTAssertEqual(UsageWindowKind.classify(durationMinutes: 359), .fiveHours)
        XCTAssertEqual(UsageWindowKind.classify(durationMinutes: 11_000), .weekly)
    }

    func testUnknownDurationIsNeverMisclassified() {
        XCTAssertEqual(UsageWindowKind.classify(durationMinutes: 60), .unknown)
        XCTAssertEqual(UsageWindowKind.classify(durationMinutes: nil), .unknown)
    }

    func testRemainingPercentIsDerivedAndClamped() {
        XCTAssertEqual(UsageWindow(usedPercent: 24, durationMinutes: 300, resetsAt: nil).remainingPercent, 76)
        XCTAssertEqual(UsageWindow(usedPercent: 120, durationMinutes: 300, resetsAt: nil).remainingPercent, 0)
        XCTAssertEqual(UsageWindow(usedPercent: -4, durationMinutes: 300, resetsAt: nil).remainingPercent, 100)
    }

    func testCountdownUsesLocalTimeDifference() {
        let now = Date(timeIntervalSince1970: 1_000)
        let window = UsageWindow(usedPercent: 1, durationMinutes: 300, resetsAt: Date(timeIntervalSince1970: 6_490))
        XCTAssertEqual(window.remainingText(now: now), "1小时31分钟后")
    }

    func testNotificationDedupeAllowsEachThresholdOncePerResetPeriod() {
        var dedupe = NotificationDedupeState()
        let firstReset = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(dedupe.shouldDeliver(kind: .fiveHours, resetsAt: firstReset, threshold: 80))
        XCTAssertFalse(dedupe.shouldDeliver(kind: .fiveHours, resetsAt: firstReset, threshold: 80))
        XCTAssertTrue(dedupe.shouldDeliver(kind: .fiveHours, resetsAt: firstReset, threshold: 95))
        XCTAssertTrue(dedupe.shouldDeliver(kind: .fiveHours, resetsAt: Date(timeIntervalSince1970: 2_000), threshold: 80))
        XCTAssertTrue(dedupe.shouldDeliver(kind: .weekly, resetsAt: firstReset, threshold: 80))
    }

    func testCacheRecordRoundTrips() throws {
        let snapshot = UsageSnapshot(
            fiveHours: UsageWindow(usedPercent: 24, durationMinutes: 300, resetsAt: Date(timeIntervalSince1970: 4_000)),
            weekly: nil,
            unknownWindows: [],
            fullResetAvailableCount: 0,
            lastSuccessfulSync: Date(timeIntervalSince1970: 3_000),
            isCached: false
        )
        let data = try JSONEncoder().encode(CacheRecord(snapshot: snapshot))
        XCTAssertEqual(try JSONDecoder().decode(CacheRecord.self, from: data), CacheRecord(snapshot: snapshot))
    }

    func testPayloadMapsOnlyRecognizedWindows() {
        let snapshot = UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(
            primary: RateLimitWindowPayload(usedPercent: 20, windowDurationMins: 300, resetsAt: 3_000),
            secondary: RateLimitWindowPayload(usedPercent: 9, windowDurationMins: 600, resetsAt: 4_000)
        ), fullResetAvailableCount: nil)
        XCTAssertEqual(snapshot.fiveHours?.remainingPercent, 80)
        XCTAssertNil(snapshot.weekly)
        XCTAssertEqual(snapshot.unknownWindows.count, 1)
    }
}

final class UsagePlanningTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_101_400)
    private func sample(weekRemaining: Int = 50, weekHours: Double = 84,
                        shortRemaining: Int = 60, shortHours: Double = 3) -> UsageSnapshot {
        UsageSnapshot(fiveHours: UsageWindow(usedPercent: 100 - shortRemaining, durationMinutes: 300,
                                            resetsAt: now.addingTimeInterval(shortHours * 3600)),
                      weekly: UsageWindow(usedPercent: 100 - weekRemaining, durationMinutes: 10080,
                                         resetsAt: now.addingTimeInterval(weekHours * 3600)),
                      unknownWindows: [], fullResetAvailableCount: nil, lastSuccessfulSync: now, isCached: false)
    }
    func testBalancedPaceUsesSeparateDenominators() throws {
        let plan = UsagePlan.make(snapshot: sample(), now: now)
        XCTAssertEqual(plan.state, .balanced)
        XCTAssertEqual(try XCTUnwrap(plan.weeklyBudgetNext24Hours), 50 / 3.5, accuracy: 0.001)
        XCTAssertEqual(plan.shortBudgetNextHour, 20)
    }
    func testWeeklyBudgetOverridesAbundantShortWindow() {
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 15, shortRemaining: 90, shortHours: 0.5), now: now).state, .slowDown)
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 0, shortRemaining: 100), now: now).state, .exhausted)
    }
    func testIncreaseAndShortWindowOpportunity() {
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 80), now: now).state, .increase)
        XCTAssertEqual(UsagePlan.make(snapshot: sample(shortHours: 0.5), now: now).state, .useWindow)
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 80, shortRemaining: 10), now: now).state, .waitShort)
    }
    func testFinalHoursNeverBudgetMoreThanRemaining() {
        let plan = UsagePlan.make(snapshot: sample(weekRemaining: 10, weekHours: 6, shortRemaining: 20, shortHours: 0.25), now: now)
        XCTAssertEqual(plan.state, .finishWeek)
        XCTAssertEqual(plan.weeklyBudgetNext24Hours, 10)
        XCTAssertEqual(plan.shortBudgetNextHour, 20)
    }
    func testStaleMissingOfflineFutureAndExpiredDataCannotPlan() {
        var stale = sample()
        stale.lastSuccessfulSync = now.addingTimeInterval(-301)
        var missing = sample()
        missing.weekly = nil
        var cached = sample()
        cached.isCached = true
        var future = sample()
        future.lastSuccessfulSync = now.addingTimeInterval(1)
        for snapshot in [stale, missing, cached, future, sample(weekHours: 0), sample(shortHours: 0), sample(weekHours: 200)] {
            let plan = UsagePlan.make(snapshot: snapshot, now: now)
            XCTAssertEqual(plan.state, .unavailable)
            XCTAssertNil(plan.weeklyBudgetNext24Hours)
        }
        XCTAssertEqual(UsagePlan.make(snapshot: sample(), now: now, connected: false).state, .unavailable)
    }
    func testTenPointBoundary() {
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 60), now: now).state, .increase)
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 59), now: now).state, .balanced)
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 40), now: now).state, .slowDown)
        XCTAssertEqual(UsagePlan.make(snapshot: sample(weekRemaining: 41), now: now).state, .balanced)
    }
    func testNotificationCooldownDedupAndSuccessfulDeliveryPersistence() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var state = PlanningNotificationState()
        let plan = UsagePlan.make(snapshot: sample(weekRemaining: 80), now: now)
        XCTAssertTrue(state.shouldNotify(plan, now: now, calendar: calendar, quietAtNight: false))
        state.record(plan, now: now, calendar: calendar)
        XCTAssertFalse(state.shouldNotify(plan, now: now, calendar: calendar, quietAtNight: false))
        let changed = UsagePlan.make(snapshot: sample(weekRemaining: 30), now: now)
        XCTAssertFalse(state.shouldNotify(changed, now: now, calendar: calendar, quietAtNight: false))
        let exhausted = UsagePlan.make(snapshot: sample(weekRemaining: 0), now: now)
        XCTAssertTrue(state.shouldNotify(exhausted, now: now, calendar: calendar, quietAtNight: false))
        let name = "CodexMeterPlanningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        CacheService(defaults: defaults).save(planningNotifications: state)
        XCTAssertEqual(CacheService(defaults: defaults).loadPlanningNotifications(), state)
    }
    func testQuietHoursAndUnchangedNormalStateStaySilent() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let night = calendar.startOfDay(for: now).addingTimeInterval(23 * 3600)
        var snapshot = sample(weekRemaining: 80)
        snapshot.lastSuccessfulSync = night
        snapshot.fiveHours = UsageWindow(usedPercent: 20, durationMinutes: 300, resetsAt: night.addingTimeInterval(18000))
        let plan = UsagePlan.make(snapshot: snapshot, now: night)
        let state = PlanningNotificationState()
        XCTAssertFalse(state.shouldNotify(plan, now: night, calendar: calendar))
        XCTAssertTrue(state.shouldNotify(plan, now: night, calendar: calendar, quietAtNight: false))
        XCTAssertFalse(state.shouldNotify(UsagePlan.make(snapshot: sample(), now: now), now: now, quietAtNight: false))
    }
    func testNoNotificationForExpiredPlanAndNewCycleHasNewKey() {
        let plan = UsagePlan.make(snapshot: sample(weekRemaining: 80), now: now)
        var state = PlanningNotificationState()
        XCTAssertFalse(state.shouldNotify(plan, now: now.addingTimeInterval(301), quietAtNight: false))
        state.record(plan, now: now)
        let later = now.addingTimeInterval(7201)
        var snapshot = sample(weekRemaining: 80, weekHours: 48)
        snapshot.lastSuccessfulSync = later
        let newCycle = UsagePlan.make(snapshot: snapshot, now: later)
        XCTAssertTrue(state.shouldNotify(newCycle, now: later, quietAtNight: false))
    }
    func testPlanningExportIsOptionalAndOfflineCannotRecommend() throws {
        let payload = ScriptableUsageSnapshot(snapshot: sample(), sourceStatus: .connected, exportedAt: now)
        XCTAssertEqual(payload.planning?.state, .balanced)
        let data = try ScriptableJSONCoding.encoder().encode(payload)
        XCTAssertEqual(try ScriptableJSONCoding.decoder().decode(ScriptableUsageSnapshot.self, from: data), payload)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "planning")
        let decoded = try ScriptableJSONCoding.decoder().decode(ScriptableUsageSnapshot.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(decoded.planning)
        XCTAssertEqual(ScriptableUsageSnapshot(snapshot: sample(), sourceStatus: .cached, exportedAt: now).planning?.state, .unavailable)
    }
}
