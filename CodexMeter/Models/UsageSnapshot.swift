import Foundation

struct UsageSnapshot: Codable, Equatable {
    var fiveHours: UsageWindow?
    var weekly: UsageWindow?
    var unknownWindows: [UsageWindow]
    var fullResetAvailableCount: Int?
    var lastSuccessfulSync: Date
    var isCached: Bool
    var fullResetCredits: [RateLimitResetCredit]? = nil
    var isCheckingResetDetails: Bool? = nil
    var resetDetailsAreCached: Bool? = nil
    var resetDetailsLastSuccessfulSync: Date? = nil
    var lastEarlyRecovery: EarlyRecoverySummary? = nil

    var fiveHourSync: Date? = nil
    var weeklySync: Date? = nil
    var oldestQuotaSync: Date {
        [fiveHours == nil ? nil : fiveHourSync, weekly == nil ? nil : weeklySync]
            .compactMap { $0 }.min() ?? lastSuccessfulSync
    }

    var hasAnyWindow: Bool { fiveHours != nil || weekly != nil || !unknownWindows.isEmpty }
    var sortedAvailableResetCredits: [RateLimitResetCredit] {
        (fullResetCredits ?? []).filter { $0.status == "available" && $0.resetType == "codexRateLimits" }
            .sorted { ($0.expiresAt ?? Int.max, $0.grantedAt) < ($1.expiresAt ?? Int.max, $1.grantedAt) }
    }

    mutating func applyResetCredits(_ summary: RateLimitResetCredits?, previous: UsageSnapshot?) {
        fullResetAvailableCount = summary?.availableCount
        fullResetCredits = summary?.credits
        resetDetailsAreCached = nil
        resetDetailsLastSuccessfulSync = summary?.credits != nil ? Date.now : nil
        // A changed count invalidates the old list. Even an unchanged count does
        // not prove the identities are unchanged, so retained dates are labelled.
        if let summary, summary.availableCount > 0, summary.credits == nil,
           previous?.fullResetAvailableCount == summary.availableCount,
           let oldCredits = previous?.fullResetCredits, !oldCredits.isEmpty {
            fullResetCredits = oldCredits
            resetDetailsAreCached = true
            resetDetailsLastSuccessfulSync = previous?.resetDetailsLastSuccessfulSync
        }
    }

    mutating func mergeSparse(_ update: RateLimitSnapshot, at now: Date = .now) {
        if fiveHours != nil && fiveHourSync == nil { fiveHourSync = lastSuccessfulSync }
        if weekly != nil && weeklySync == nil { weeklySync = lastSuccessfulSync }
        let updated = UsageSnapshot.from(rateLimitSnapshot: update, fullResetAvailableCount: fullResetAvailableCount, date: lastSuccessfulSync, isCached: isCached)
        if let window = updated.fiveHours { fiveHours = window; fiveHourSync = now }
        if let window = updated.weekly { weekly = window; weeklySync = now }
        if !updated.unknownWindows.isEmpty { unknownWindows = updated.unknownWindows }
    }

    static func from(rateLimitSnapshot: RateLimitSnapshot, fullResetAvailableCount: Int?, date: Date = .now, isCached: Bool = false) -> UsageSnapshot {
        var fiveHours: UsageWindow?
        var weekly: UsageWindow?
        var unknown: [UsageWindow] = []
        for payload in rateLimitSnapshot.validWindows {
            let window = UsageWindow(usedPercent: payload.usedPercent, durationMinutes: payload.windowDurationMins, resetsAt: payload.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) })
            switch window.kind {
            case .fiveHours: fiveHours = window
            case .weekly: weekly = window
            case .unknown: unknown.append(window)
            }
        }
        return UsageSnapshot(fiveHours: fiveHours, weekly: weekly, unknownWindows: unknown, fullResetAvailableCount: fullResetAvailableCount, lastSuccessfulSync: date, isCached: isCached, fiveHourSync: fiveHours == nil ? nil : date, weeklySync: weekly == nil ? nil : date)
    }
}

struct RateLimitWindowPayload: Codable, Equatable {
    let usedPercent: Int
    let windowDurationMins: Int?
    let resetsAt: Int?
}

struct RateLimitSnapshot: Codable, Equatable {
    // Reject ambiguous windows before UsageWindow clamps values for display.
    var validWindows: [RateLimitWindowPayload] {
        let windows = [primary, secondary].compactMap { $0 }
        let grouped = Dictionary(grouping: windows) { UsageWindowKind.classify(durationMinutes: $0.windowDurationMins) }
        return windows.filter {
            let kind = UsageWindowKind.classify(durationMinutes: $0.windowDurationMins)
            return (0...100).contains($0.usedPercent) && (kind == .unknown || grouped[kind]?.count == 1)
        }
    }

    let primary: RateLimitWindowPayload?
    let secondary: RateLimitWindowPayload?
}

struct RateLimitResetCredits: Codable, Equatable {
    let availableCount: Int
    var credits: [RateLimitResetCredit]? = nil
}

struct RateLimitResetCredit: Codable, Equatable {
    let grantedAt: Int
    let expiresAt: Int?
    let status: String
    let resetType: String
    var id: String? = nil

    var grantedDate: Date { Date(timeIntervalSince1970: TimeInterval(grantedAt)) }
    var expiryDate: Date? { expiresAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
    var notificationKey: String { id ?? "\(grantedAt).\(expiresAt ?? 0).\(resetType)" }
    enum ExpiryUrgency { case expired, today, withinThreeDays, withinWeek, normal }

    func expiryUrgency(now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> ExpiryUrgency {
        guard status == "available", resetType == "codexRateLimits", let expiryDate else { return .normal }
        guard expiryDate > now else { return .expired }
        if calendar.isDate(expiryDate, inSameDayAs: now) { return .today }
        let remaining = expiryDate.timeIntervalSince(now)
        if remaining <= 3 * 86_400 { return .withinThreeDays }
        if remaining <= 7 * 86_400 { return .withinWeek }
        return .normal
    }

    func isExpiringSoon(now: Date = .now) -> Bool {
        guard status == "available", resetType == "codexRateLimits", let expiryDate else { return false }
        return expiryDate > now && expiryDate.timeIntervalSince(now) <= 3 * 86_400
    }
    func expiryText(now: Date = .now) -> String {
        guard let expiryDate else { return "未设置到期日期" }
        guard expiryDate > now else { return "已到期，等待更新" }
        let hours = Int(ceil(expiryDate.timeIntervalSince(now) / 3600))
        if hours >= 24 { return "还有 \(hours / 24) 天 \(hours % 24) 小时到期" }
        return "还有 \(hours) 小时到期"
    }
}

struct AccountRateLimitsResponse: Codable {
    let rateLimits: RateLimitSnapshot
    let rateLimitsByLimitId: [String: RateLimitSnapshot]?
    let rateLimitResetCredits: RateLimitResetCredits?
}
