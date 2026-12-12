import Foundation

struct EarlyRecoveryRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    let kind: UsageWindowKind
    let observedAt: Date
    let previousObservedAt: Date
    let previousRemainingPercent: Int
    let scheduledResetAt: Date
    var observedRemainingPercent: Int? = nil

    var acrossGap: Bool? = nil
    var remainingAfterRecovery: Int { observedRemainingPercent ?? 100 }

    var isValid: Bool {
        kind != .unknown && (0..<100).contains(previousRemainingPercent)
            && (0...100).contains(remainingAfterRecovery) && remainingAfterRecovery > previousRemainingPercent
            && previousObservedAt < observedAt && observedAt < scheduledResetAt
    }

    static func sanitized(_ records: [Self]) -> [Self] {
        var seen: Set<UUID> = []
        return Array(records.filter(\.isValid).sorted { $0.observedAt > $1.observedAt }
            .filter { seen.insert($0.id).inserted }.prefix(200))
    }
}

struct EarlyRecoverySummary: Codable, Equatable {
    let fiveHour: Date?
    let weekly: Date?

    var acrossGap: Bool? = nil
    private enum CodingKeys: String, CodingKey { case fiveHour, weekly, acrossGap }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(fiveHour, forKey: .fiveHour)
        try values.encode(weekly, forKey: .weekly)
        try values.encodeIfPresent(acrossGap, forKey: .acrossGap)
    }

    static func make(records: [EarlyRecoveryRecord]) -> Self? {
        let valid = EarlyRecoveryRecord.sanitized(records)
        let five = valid.first { $0.kind == .fiveHours }?.observedAt
        let week = valid.first { $0.kind == .weekly }?.observedAt
        return five == nil && week == nil ? nil : Self(fiveHour: five, weekly: week, acrossGap: valid.first?.acrossGap)
    }

    func date(for kind: UsageWindowKind) -> Date? {
        switch kind {
        case .fiveHours: return fiveHour
        case .weekly: return weekly
        case .unknown: return nil
        }
    }
}

struct EarlyRecoveryTracker {
    private struct Observation {
        let usedPercent: Int
        let resetsAt: Date?
        let observedAt: Date
        var acrossGap = false
    }
    private var previous: [UsageWindowKind: Observation] = [:]

    private struct Pending {
        let record: EarlyRecoveryRecord
        let count: Int
        let earliestExpiry: Date
    }
    private var pending: [UsageWindowKind: Pending] = [:]

    // A sparse event may precede the first full read. Keep the first
    // observation private until the next full read confirms a count drop.
    mutating func stageEvent(_ update: RateLimitSnapshot, before old: UsageSnapshot, at now: Date) {
        guard let count = old.fullResetAvailableCount, count > 0,
              let expiry = old.sortedAvailableResetCredits.first?.expiryDate else { return }
        var probe = EarlyRecoveryTracker()
        probe.seedGap(from: old, at: now)
        for record in probe.observe(update, at: now, complete: false)
            where previous[record.kind] == nil && pending[record.kind] == nil {
            pending[record.kind] = Pending(record: record, count: count, earliestExpiry: expiry)
        }
    }

    mutating func confirmedEvents(count: Int?, at now: Date) -> [EarlyRecoveryRecord] {
        defer { pending.removeAll() }
        guard let count, count >= 0 else { return [] }
        return pending.values.compactMap {
            count < $0.count && now < $0.earliestExpiry ? $0.record : nil
        }
    }

    // A cached observation alone cannot establish a recovery. Require a
    // decrease in credits and rule out expiry during the observation gap.
    mutating func resume(from old: UsageSnapshot, count: Int?, at now: Date) {
        guard let before = old.fullResetAvailableCount, let count, count >= 0, before > count else { return }
        seedGap(from: old, at: now)
    }

    private mutating func seedGap(from old: UsageSnapshot, at now: Date) {
        guard let before = old.fullResetAvailableCount, before > 0, old.resetDetailsAreCached != true,
              old.sortedAvailableResetCredits.count == before,
              old.sortedAvailableResetCredits.allSatisfy({ ($0.expiryDate ?? .distantPast) > now }) else { return }
        for (window, date) in [(old.fiveHours, old.fiveHourSync), (old.weekly, old.weeklySync)] {
            guard let window, previous[window.kind] == nil,
                  let end = window.resetsAt, end > now else { continue }
            previous[window.kind] = Observation(usedPercent: window.usedPercent, resetsAt: end,
                                               observedAt: date ?? old.lastSuccessfulSync, acrossGap: true)
        }
    }

    mutating func reset() { previous.removeAll(); pending.removeAll() }

    mutating func observe(_ update: RateLimitSnapshot, at now: Date, complete: Bool) -> [EarlyRecoveryRecord] {
        var supplied: [UsageWindowKind: RateLimitWindowPayload] = [:]
        var ambiguous: Set<UsageWindowKind> = []
        for payload in [update.primary, update.secondary].compactMap({ $0 }) {
            let kind = UsageWindowKind.classify(durationMinutes: payload.windowDurationMins)
            guard kind != .unknown else { continue }
            if supplied[kind] != nil { ambiguous.insert(kind) }
            supplied[kind] = payload
        }
        if complete {
            for kind in [UsageWindowKind.fiveHours, .weekly] where supplied[kind] == nil {
                // An old full response must not erase a more recent event baseline.
                if let old = previous[kind], now > old.observedAt { previous[kind] = nil }
            }
        }
        var records: [EarlyRecoveryRecord] = []
        for kind in [UsageWindowKind.fiveHours, .weekly] {
            guard let payload = supplied[kind] else { continue }
            if let old = previous[kind], now <= old.observedAt { continue }
            // Inspect RAW percentages: UsageWindow clamps invalid inputs to 0/100 for display.
            guard !ambiguous.contains(kind), (0...100).contains(payload.usedPercent) else {
                previous[kind] = nil
                continue
            }
            let deadline = payload.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            if let old = previous[kind], payload.usedPercent < old.usedPercent,
               let expected = old.resetsAt, now < expected,
               (deadline.map { $0 > now } ?? true) {
                // A lower nonzero usage needs evidence that a new window began between the two reads.
                let startsNewWindow = deadline.flatMap { end in
                    payload.windowDurationMins.map { end.addingTimeInterval(-Double($0) * 60) }
                }.map { start in
                    deadline.map { $0 > expected } == true && old.observedAt < start && start <= now
                } ?? false
                if payload.usedPercent == 0 || startsNewWindow {
                    records.append(EarlyRecoveryRecord(kind: kind, observedAt: now,
                        previousObservedAt: old.observedAt, previousRemainingPercent: 100 - old.usedPercent,
                        scheduledResetAt: expected, observedRemainingPercent: 100 - payload.usedPercent, acrossGap: old.acrossGap ? true : nil))
                }
            }
            previous[kind] = Observation(usedPercent: payload.usedPercent, resetsAt: deadline, observedAt: now)
        }
        return records
    }
}
