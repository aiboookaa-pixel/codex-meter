import XCTest
import SwiftUI
import Combine
@testable import CodexMeter

final class UsageServiceRecoveryTests: XCTestCase {
    @MainActor
    func testHoverExpandsFourthGiftAndBoundsLongLists() {
        let credit = RateLimitResetCredit(grantedAt: 1, expiresAt: 1000, status: "available", resetType: "codexRateLimits")
        func height(_ count: Int, _ expanded: Bool) -> CGFloat {
            NSHostingView(rootView: GiftExpiryRows(credits: Array(repeating: credit, count: count), expanded: expanded).frame(width: 260)).fittingSize.height
        }
        XCTAssertEqual(height(4, false), height(3, true), accuracy: 1)
        XCTAssertGreaterThan(height(4, true), height(4, false))
        XCTAssertEqual(height(12, true), height(50, true), accuracy: 1)
    }

    @MainActor
    func testDetailsFailureDoesNotTurnFreshQuotaOffline() async throws {
        let defaults = UserDefaults(suiteName: "DetailsFailure.\(UUID().uuidString)")!
        var attempted = false
        let raw = RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 10, windowDurationMins: 300, resetsAt: 2000000000), secondary: nil)
        let service = UsageService(cache: CacheService(defaults: defaults), scriptableSync: ScriptableSyncService(defaults: defaults), readUsage: { detailed in
            if detailed { attempted = true; throw CodexAppServerClientError.requestTimedOut }
            return AccountRateLimitsResponse(rateLimits: raw, rateLimitsByLimitId: nil, rateLimitResetCredits: RateLimitResetCredits(availableCount: 1))
        })
        await service.refresh()
        for _ in 0..<1000 where !attempted { await Task.yield() }
        XCTAssertTrue(attempted)
        XCTAssertEqual(service.connectionStatus, .connected)
        XCTAssertEqual(service.snapshot?.fiveHours?.usedPercent, 10)
    }

    @MainActor
    func testLateRefreshCannotOverwriteNewerEvent() async throws {
        let defaults = UserDefaults(suiteName: "RaceTest.\(UUID().uuidString)")!
        let cache = CacheService(defaults: defaults)
        let seed = RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 10, windowDurationMins: 300, resetsAt: 2000000000), secondary: nil)
        cache.save(snapshot: UsageSnapshot.from(rateLimitSnapshot: seed, fullResetAvailableCount: nil))
        let client = CodexAppServerClient()
        var pending: CheckedContinuation<AccountRateLimitsResponse, Error>?
        let service = UsageService(client: client, cache: cache, scriptableSync: ScriptableSyncService(defaults: defaults), readUsage: { _ in
            try await withCheckedThrowingContinuation { pending = $0 }
        })
        let refresh = Task { await service.refresh() }
        while pending == nil { await Task.yield() }
        client.onRateLimitsUpdated?(RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 35, windowDurationMins: 300, resetsAt: 2000000000), secondary: nil))
        while service.snapshot?.fiveHours?.usedPercent != 35 { await Task.yield() }
        pending?.resume(returning: AccountRateLimitsResponse(rateLimits: seed, rateLimitsByLimitId: nil, rateLimitResetCredits: nil))
        await refresh.value
        XCTAssertEqual(service.snapshot?.fiveHours?.usedPercent, 35)
        XCTAssertEqual(service.connectionStatus, .connected)
    }

    @MainActor
    func testQuotaPublishesBeforeDetailsAndDetailsPreserveNewerEvent() async throws {
        let defaults = UserDefaults(suiteName: "DetailsTest.\(UUID().uuidString)")!
        let client = CodexAppServerClient()
        let raw = RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 10, windowDurationMins: 300, resetsAt: 2000000000), secondary: nil)
        var pending: CheckedContinuation<AccountRateLimitsResponse, Error>?
        let service = UsageService(client: client, cache: CacheService(defaults: defaults), scriptableSync: ScriptableSyncService(defaults: defaults), readUsage: { detailed in
            if detailed { return try await withCheckedThrowingContinuation { pending = $0 } }
            return AccountRateLimitsResponse(rateLimits: raw, rateLimitsByLimitId: nil, rateLimitResetCredits: RateLimitResetCredits(availableCount: 1))
        })
        await service.refresh()
        XCTAssertEqual(service.connectionStatus, .connected)
        XCTAssertEqual(service.snapshot?.fiveHours?.usedPercent, 10)
        XCTAssertEqual(service.snapshot?.isCheckingResetDetails, true)
        XCTAssertEqual(service.snapshot.flatMap(ScriptableFullReset.from)?.isCheckingDetails, true)
        while pending == nil { await Task.yield() }
        client.onRateLimitsUpdated?(RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: 35, windowDurationMins: 300, resetsAt: 2000000000), secondary: nil))
        while service.snapshot?.fiveHours?.usedPercent != 35 { await Task.yield() }
        let sync = service.snapshot?.lastSuccessfulSync
        let credit = RateLimitResetCredit(grantedAt: 100, expiresAt: 2000000000, status: "available", resetType: "codexRateLimits")
        pending?.resume(returning: AccountRateLimitsResponse(rateLimits: raw, rateLimitsByLimitId: nil, rateLimitResetCredits: RateLimitResetCredits(availableCount: 1, credits: [credit])))
        for _ in 0..<1000 where service.snapshot?.fullResetCredits == nil { await Task.yield() }
        XCTAssertEqual(service.snapshot?.fullResetCredits, [credit])
        XCTAssertEqual(service.snapshot?.fiveHours?.usedPercent, 35)
        XCTAssertEqual(service.snapshot?.lastSuccessfulSync, sync)
        XCTAssertNotNil(service.snapshot?.resetDetailsLastSuccessfulSync)
        XCTAssertNil(service.snapshot?.isCheckingResetDetails)
    }

    @MainActor
    func testEveryPageActivatesFromMenuBarModeAndBecomesKey() async {
        let originalPolicy = NSApp.activationPolicy()
        let coordinator = makeWindowCoordinator()
        defer {
            for page in WindowCoordinator.Page.allCases { coordinator.window(for: page).close() }
            NSApp.setActivationPolicy(originalPolicy)
        }
        for page in WindowCoordinator.Page.allCases {
            NSApp.setActivationPolicy(.accessory)
            NSApp.deactivate()
            let window = coordinator.window(for: page)
            window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            coordinator.show(page)
            await waitForFocus(window)
            XCTAssertEqual(NSApp.activationPolicy(), .regular)
            XCTAssertTrue(NSApp.isActive, "\(page) must activate the app")
            XCTAssertTrue(window.isVisible)
            XCTAssertTrue(window.isKeyWindow, "\(page) must receive keyboard focus")
            XCTAssertEqual(window.level, .normal)
            window.close()
            XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        }
    }

    @MainActor
    func testRepeatedRequestsRaiseTheRequestedPageAndReuseItsWindow() async {
        let coordinator = makeWindowCoordinator()
        let originalPolicy = NSApp.activationPolicy()
        defer {
            for page in WindowCoordinator.Page.allCases { coordinator.window(for: page).close() }
            NSApp.setActivationPolicy(originalPolicy)
        }
        let settings = coordinator.window(for: .settings)
        let history = coordinator.window(for: .earlyRecoveryHistory)
        for window in [settings, history] { window.setFrameOrigin(NSPoint(x: -10000, y: -10000)) }
        for page in [WindowCoordinator.Page.settings, .earlyRecoveryHistory, .settings, .earlyRecoveryHistory] {
            coordinator.show(page)
            let window = coordinator.window(for: page)
            await waitForFocus(window)
            XCTAssertTrue(window.isKeyWindow)
            XCTAssertTrue(window === (page == .settings ? settings : history))
        }
        settings.close()
        coordinator.show(.settings)
        await waitForFocus(settings)
        XCTAssertTrue(settings.isKeyWindow)
        XCTAssertTrue(coordinator.window(for: .settings) === settings)
    }

    @MainActor
    func testClosingLastPageRestoresMenuBarPolicyWithoutClosingOtherPage() async {
        let originalPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        let coordinator = makeWindowCoordinator()
        let settings = coordinator.window(for: .settings)
        let history = coordinator.window(for: .earlyRecoveryHistory)
        defer { settings.close(); history.close(); NSApp.setActivationPolicy(originalPolicy) }
        for window in [settings, history] { window.setFrameOrigin(NSPoint(x: -10000, y: -10000)) }
        coordinator.show(.settings)
        coordinator.show(.earlyRecoveryHistory)
        await waitForFocus(history)
        history.close()
        XCTAssertTrue(settings.isVisible)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)
        settings.close()
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    @MainActor
    func testClosingPageCancelsPendingFocusAndDoesNotReopenIt() async {
        let originalPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        let coordinator = makeWindowCoordinator()
        let window = coordinator.window(for: .settings)
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        defer { window.close(); NSApp.setActivationPolicy(originalPolicy) }
        coordinator.show(.settings)
        window.close()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    @MainActor
    private func makeWindowCoordinator() -> WindowCoordinator {
        WindowCoordinator(persistWindowFrames: false) { page in AnyView(Text(page.title)) }
    }

    @MainActor
    private func waitForFocus(_ window: NSWindow) async {
        for _ in 0..<100 {
            if NSApp.isActive && window.isKeyWindow { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @MainActor
    func testCompactPopoverFitsOneScreenWithManyGiftedResetCredits() async throws {
        let name = "CodexMeterLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let cache = CacheService(defaults: defaults)
        let now = Int(Date.now.timeIntervalSince1970)
        var snapshot = UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(
            primary: RateLimitWindowPayload(usedPercent: 28, windowDurationMins: 300, resetsAt: now + 6000),
            secondary: RateLimitWindowPayload(usedPercent: 19, windowDurationMins: 10080, resetsAt: now + 300000)
        ), fullResetAvailableCount: 12)
        let exampleCredits = [
            RateLimitResetCredit(grantedAt: now - 600000, expiresAt: now + 2000000, status: "available", resetType: "codexRateLimits"),
            RateLimitResetCredit(grantedAt: now - 100000, expiresAt: now + 2500000, status: "available", resetType: "codexRateLimits"),
            RateLimitResetCredit(grantedAt: now - 50000, expiresAt: now + 2600000, status: "available", resetType: "codexRateLimits")
        ]
        snapshot.fullResetCredits = Array(repeating: exampleCredits, count: 4).flatMap { $0 }
        cache.save(snapshot: snapshot)
        cache.save(earlyRecoveries: [
            EarlyRecoveryRecord(kind: .fiveHours, observedAt: Date.now.addingTimeInterval(-60),
                previousObservedAt: Date.now.addingTimeInterval(-120), previousRemainingPercent: 72,
                scheduledResetAt: Date.now.addingTimeInterval(6000)),
            EarlyRecoveryRecord(kind: .weekly, observedAt: Date.now.addingTimeInterval(-60),
                previousObservedAt: Date.now.addingTimeInterval(-120), previousRemainingPercent: 81,
                scheduledResetAt: Date.now.addingTimeInterval(300000))
        ])
        let client = CodexAppServerClient(executableURL: URL(fileURLWithPath: "/not-started-by-layout-test"))
        let service = UsageService(client: client, cache: cache, scriptableSync: ScriptableSyncService(defaults: defaults))
        XCTAssertNotNil(service.snapshot?.lastEarlyRecovery?.fiveHour)
        XCTAssertEqual(service.earlyRecoveryRecords.count, 2)
        try renderLayout(UsagePopoverView(service: service, windows: makeWindowCoordinator()), name: "cached", width: 380, maxHeight: 480)

        let updateApplied = expectation(description: "Layout event applied")
        let subscription = service.$snapshot.dropFirst().prefix(1).sink { _ in updateApplied.fulfill() }
        client.onRateLimitsUpdated?(RateLimitSnapshot(
            primary: RateLimitWindowPayload(usedPercent: 28, windowDurationMins: 300, resetsAt: now + 6000),
            secondary: RateLimitWindowPayload(usedPercent: 19, windowDurationMins: 10080, resetsAt: now + 300000)))
        await fulfillment(of: [updateApplied], timeout: 2)
        withExtendedLifetime(subscription) {}
        XCTAssertEqual(service.connectionStatus, .connected)
        XCTAssertFalse(try XCTUnwrap(service.snapshot).isCached)
        XCTAssertNotNil(UsagePlan.make(snapshot: service.snapshot).weeklyBudgetNext24Hours)
        try renderLayout(UsagePopoverView(service: service, windows: makeWindowCoordinator()), name: "connected", width: 380, maxHeight: 480)

        await service.reconnect() // The injected executable does not exist; no real client is started.
        XCTAssertNotNil(service.connectionDetail)
        try renderLayout(UsagePopoverView(service: service, windows: makeWindowCoordinator()), name: "connection-error", width: 380, maxHeight: 480)

        // Use a fresh, isolated suite: these fixtures must never export to iCloud.
        let missingName = "CodexMeterMissingLayout.\(UUID().uuidString)"
        let missingDefaults = try XCTUnwrap(UserDefaults(suiteName: missingName))
        defer { missingDefaults.removePersistentDomain(forName: missingName) }
        let missingCache = CacheService(defaults: missingDefaults)
        let sync = ScriptableSyncService(defaults: missingDefaults)
        let emptyService = UsageService(cache: missingCache, scriptableSync: sync)
        try renderLayout(UsagePopoverView(service: emptyService, windows: makeWindowCoordinator()), name: "unavailable", width: 380, maxHeight: 480)
        missingCache.save(snapshot: UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(
            primary: nil,
            secondary: RateLimitWindowPayload(usedPercent: 95, windowDurationMins: 10080, resetsAt: now + 300000)),
            fullResetAvailableCount: nil))
        let singleWindowService = UsageService(cache: missingCache, scriptableSync: sync)
        try renderLayout(UsagePopoverView(service: singleWindowService, windows: makeWindowCoordinator()), name: "single-window", width: 380, maxHeight: 480)
    }

    @MainActor
    func testSettingsTabsHaveBoundedNativeLayout() throws {
        let name = "CodexMeterSettingsLayout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let sync = ScriptableSyncService(defaults: defaults)
        let service = UsageService(cache: CacheService(defaults: defaults), scriptableSync: sync)
        for tab in 0...2 {
            try renderLayout(SettingsView(usageService: service, scriptableSync: sync, selectedTab: tab),
                             name: "settings-\(tab)", width: 520, maxHeight: 540)
        }
    }

    @MainActor
    private func renderLayout<V: View>(_ view: V, name: String, width: CGFloat, maxHeight: CGFloat) throws {
        for (theme, appearance, scheme) in [("light", NSAppearance.Name.aqua, ColorScheme.light), ("dark", .darkAqua, .dark)] {
            let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
            host.appearance = NSAppearance(named: appearance)
            let size = host.fittingSize
            XCTAssertEqual(size.width, width, accuracy: 1)
            XCTAssertLessThanOrEqual(size.height, maxHeight, "\(name): all cards and action buttons must fit")
            XCTAssertGreaterThan(size.height, 200)
            print("Native layout \(name)-\(theme): \(size)")
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "/private/tmp/codexmeter-ui-\(name)-\(theme).png"))
        }
    }

    @MainActor
    func testEventsSeedFreshBaselinePersistRecoveryAndIgnoreRepeatedHundredPercent() async throws {
        let name = "EarlyRecoveryServiceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Int(Date.now.timeIntervalSince1970)
        func raw(_ used: Int) -> RateLimitSnapshot {
            RateLimitSnapshot(primary: RateLimitWindowPayload(usedPercent: used, windowDurationMins: 300, resetsAt: now + 3600), secondary: nil)
        }
        let cache = CacheService(defaults: defaults)
        cache.save(snapshot: UsageSnapshot.from(rateLimitSnapshot: raw(28), fullResetAvailableCount: nil))
        let client = CodexAppServerClient(executableURL: URL(fileURLWithPath: "/not-started-by-this-test"))
        let service = UsageService(client: client, cache: cache, scriptableSync: ScriptableSyncService(defaults: defaults))
        func send(_ update: RateLimitSnapshot) async {
            let received = expectation(description: "Event applied")
            let subscription = service.$snapshot.dropFirst().prefix(1).sink { _ in received.fulfill() }
            client.onRateLimitsUpdated?(update)
            await fulfillment(of: [received], timeout: 2)
            withExtendedLifetime(subscription) {}
        }
        await send(raw(0))
        XCTAssertTrue(service.earlyRecoveryRecords.isEmpty, "Cached history must not act as a fresh observation")
        await send(raw(28))
        await send(raw(0))
        XCTAssertEqual(service.earlyRecoveryRecords.count, 1)
        await send(raw(28))
        await service.reconnect()
        await send(raw(0))
        XCTAssertEqual(service.earlyRecoveryRecords.count, 1, "First data after reconnect must not become a new record")
        XCTAssertEqual(cache.loadEarlyRecoveries().count, 1)
        XCTAssertEqual(service.earlyRecoveryRecords.first?.previousRemainingPercent, 72)
        XCTAssertEqual(service.snapshot?.lastEarlyRecovery?.fiveHour, service.earlyRecoveryRecords.first?.observedAt)
        XCTAssertEqual(cache.loadEarlyRecoveries(), service.earlyRecoveryRecords)
        await send(raw(0))
        XCTAssertEqual(service.earlyRecoveryRecords.count, 1)
    }

    @MainActor
    func testMenuBarLabelUpdatesWhilePopoverIsClosed() async throws {
        let name = "CodexMeterMenuBarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let client = CodexAppServerClient(executableURL: URL(fileURLWithPath: "/not-started-by-label-test"))
        let reset = Int(Date.now.timeIntervalSince1970) + 3600
        func send(_ used: Int) async {
            client.onRateLimitsUpdated?(RateLimitSnapshot(
                primary: RateLimitWindowPayload(usedPercent: used, windowDurationMins: 300, resetsAt: reset),
                secondary: nil))
            // Allow the MainActor event and SwiftUI rendering transaction to complete.
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        // Seed a connected snapshot; the second event changes only the percentage.
        let cache = CacheService(defaults: defaults)
        cache.save(snapshot: UsageSnapshot.from(rateLimitSnapshot: RateLimitSnapshot(
            primary: RateLimitWindowPayload(usedPercent: 28, windowDurationMins: 300, resetsAt: reset),
            secondary: nil), fullResetAvailableCount: nil))
        // applyEvent needs an existing snapshot, as it does in the running app.
        let liveService = UsageService(client: client, cache: cache,
                                       scriptableSync: ScriptableSyncService(defaults: defaults))
        await send(28)
        let host = NSHostingView(rootView: MenuBarLabelView(service: liveService)
            .defaultAppStorage(defaults)
            .environment(\.colorScheme, .light))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: 200, height: 28)
        func renderedLabel() throws -> Data {
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let before = try renderedLabel()
        await send(54)
        XCTAssertEqual(liveService.snapshot?.fiveHours?.remainingPercent, 46)
        XCTAssertEqual(liveService.connectionStatus, .connected)
        XCTAssertNotEqual(try renderedLabel(), before, "The menu label must observe quota changes without reopening the popover")
    }

    func testRefreshGatePreventsOverlappingRequestsAndCanBeReleased() {
        var gate = RefreshGate()

        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.begin())

        gate.end()
        XCTAssertTrue(gate.begin())
    }

    @MainActor
    func testManualRequestsQueueOnlyOneFollowUp() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let seed = RateLimitSnapshot(primary: .init(usedPercent: 10, windowDurationMins: 300, resetsAt: nil), secondary: nil)
        let response = AccountRateLimitsResponse(rateLimits: seed, rateLimitsByLimitId: nil, rateLimitResetCredits: nil)
        var calls = 0
        var pending: CheckedContinuation<AccountRateLimitsResponse, Never>?
        let service = UsageService(cache: CacheService(defaults: defaults), scriptableSync: ScriptableSyncService(defaults: defaults), readUsage: { _ in
            calls += 1
            if calls == 1 { return await withCheckedContinuation { pending = $0 } }
            return response
        })
        let first = Task { await service.refresh() }
        while pending == nil { await Task.yield() }
        for _ in 0..<3 { await service.refresh(forceScriptableExport: true) }
        pending?.resume(returning: response)
        await first.value
        for _ in 0..<100 where calls < 2 { await Task.yield() }
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testFirstEventAfterRestartWaitsForGiftEvidence() async throws {
        for count in [0, 1] {
            let name = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let cache = CacheService(defaults: defaults)
            let client = CodexAppServerClient()
            let now = Int(Date.now.timeIntervalSince1970)
            func raw(_ used: Int) -> RateLimitSnapshot {
                .init(primary: .init(usedPercent: used, windowDurationMins: 300, resetsAt: now + 600), secondary: nil)
            }
            var old = UsageSnapshot.from(rateLimitSnapshot: raw(60), fullResetAvailableCount: 1, date: Date.now.addingTimeInterval(-60))
            old.fullResetCredits = [.init(grantedAt: now - 100, expiresAt: now + 3600, status: "available", resetType: "codexRateLimits")]
            cache.save(snapshot: old)
            let service = UsageService(client: client, cache: cache, scriptableSync: ScriptableSyncService(defaults: defaults), readUsage: { _ in
                .init(rateLimits: raw(0), rateLimitsByLimitId: nil, rateLimitResetCredits: .init(availableCount: count, credits: count == 0 ? [] : old.fullResetCredits))
            })
            client.onRateLimitsUpdated?(raw(0))
            for _ in 0..<100 where service.snapshot?.fiveHours?.usedPercent != 0 { await Task.yield() }
            XCTAssertEqual(service.snapshot?.fiveHours?.usedPercent, 0)
            XCTAssertTrue(service.earlyRecoveryRecords.isEmpty)
            await service.refresh()
            await service.refresh()
            XCTAssertEqual(service.earlyRecoveryRecords.count, count == 0 ? 1 : 0)
            if count == 0 { XCTAssertEqual(service.earlyRecoveryRecords.first?.acrossGap, true) }
        }
    }
}
