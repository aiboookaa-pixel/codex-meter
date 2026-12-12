import Foundation

struct ScriptableUsageWindow: Codable, Equatable {
    let usedPercent: Int
    let remainingPercent: Int
    let resetAt: Date?

    let syncedAt: Date?
    init(_ window: UsageWindow, syncedAt: Date? = nil) {
        self.syncedAt = syncedAt
        usedPercent = window.usedPercent
        remainingPercent = window.remainingPercent
        resetAt = window.resetsAt
    }

    private enum CodingKeys: String, CodingKey {
        case usedPercent
        case remainingPercent
        case syncedAt, resetAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(usedPercent, forKey: .usedPercent)
        try container.encode(remainingPercent, forKey: .remainingPercent)
        try container.encodeIfPresent(syncedAt, forKey: .syncedAt)
        if let resetAt {
            try container.encode(resetAt, forKey: .resetAt)
        } else {
            try container.encodeNil(forKey: .resetAt)
        }
    }
}

struct ScriptableFullReset: Codable, Equatable {
    struct Credit: Codable, Equatable {
        let expiresAt: Date?
    }
    let availableCount: Int?
    let credits: [Credit]?
    var latestGrantedAt: Date? = nil
    var isCheckingDetails: Bool? = nil
    var detailsAreCached: Bool? = nil
    var detailsLastSuccessfulSync: Date? = nil

    static func from(_ snapshot: UsageSnapshot) -> Self? {
        guard snapshot.fullResetAvailableCount != nil || snapshot.fullResetCredits != nil else { return nil }
        return Self(availableCount: snapshot.fullResetAvailableCount,
                    credits: snapshot.fullResetCredits.map { _ in
                        snapshot.sortedAvailableResetCredits.map { Credit(expiresAt: $0.expiryDate) }
                    }, latestGrantedAt: snapshot.fullResetCredits?
                        .filter { $0.resetType == "codexRateLimits" && $0.grantedAt > 0 }
                        .map(\.grantedDate).max(),
                    isCheckingDetails: snapshot.isCheckingResetDetails,
                    detailsAreCached: snapshot.resetDetailsAreCached,
                    detailsLastSuccessfulSync: snapshot.resetDetailsLastSuccessfulSync)
    }
}

struct ScriptableUsageSnapshot: Codable, Equatable {
    let schemaVersion: Int
    let fiveHour: ScriptableUsageWindow?
    let weekly: ScriptableUsageWindow?
    let sourceLastSuccessfulSync: Date
    let exportedAt: Date
    let sourceStatus: String
    let fullReset: ScriptableFullReset?
    let planning: UsagePlan?
    let lastEarlyRecovery: EarlyRecoverySummary?

    init(snapshot: UsageSnapshot, sourceStatus: ConnectionStatus, exportedAt: Date = .now) {
        schemaVersion = 1
        fiveHour = snapshot.fiveHours.map { ScriptableUsageWindow($0, syncedAt: snapshot.fiveHourSync ?? snapshot.lastSuccessfulSync) }
        weekly = snapshot.weekly.map { ScriptableUsageWindow($0, syncedAt: snapshot.weeklySync ?? snapshot.lastSuccessfulSync) }
        sourceLastSuccessfulSync = snapshot.lastSuccessfulSync
        self.exportedAt = exportedAt
        self.sourceStatus = sourceStatus.scriptableValue
        fullReset = ScriptableFullReset.from(snapshot)
        planning = UsagePlan.make(snapshot: snapshot, now: exportedAt, connected: sourceStatus == .connected)
        lastEarlyRecovery = snapshot.lastEarlyRecovery
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case fiveHour
        case weekly
        case sourceLastSuccessfulSync
        case exportedAt
        case sourceStatus
        case fullReset
        case planning
        case lastEarlyRecovery
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        if let fiveHour {
            try container.encode(fiveHour, forKey: .fiveHour)
        } else {
            try container.encodeNil(forKey: .fiveHour)
        }
        if let weekly {
            try container.encode(weekly, forKey: .weekly)
        } else {
            try container.encodeNil(forKey: .weekly)
        }
        try container.encode(sourceLastSuccessfulSync, forKey: .sourceLastSuccessfulSync)
        try container.encode(exportedAt, forKey: .exportedAt)
        try container.encode(sourceStatus, forKey: .sourceStatus)
        try container.encode(fullReset, forKey: .fullReset)
        try container.encodeIfPresent(planning, forKey: .planning)
        try container.encodeIfPresent(lastEarlyRecovery, forKey: .lastEarlyRecovery)
    }
}

enum ScriptableJSONCoding {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

struct ScriptableExportFingerprint: Equatable {
    let fiveHour: ScriptableUsageWindow?
    let weekly: ScriptableUsageWindow?
    let sourceStatus: String
    let sourceLastSuccessfulSync: Date
    let fullReset: ScriptableFullReset?
    let lastEarlyRecovery: EarlyRecoverySummary?

    init(snapshot: UsageSnapshot, sourceStatus: ConnectionStatus) {
        fiveHour = snapshot.fiveHours.map { ScriptableUsageWindow($0, syncedAt: snapshot.fiveHourSync ?? snapshot.lastSuccessfulSync) }
        weekly = snapshot.weekly.map { ScriptableUsageWindow($0, syncedAt: snapshot.weeklySync ?? snapshot.lastSuccessfulSync) }
        self.sourceStatus = sourceStatus.scriptableValue
        sourceLastSuccessfulSync = snapshot.lastSuccessfulSync
        fullReset = ScriptableFullReset.from(snapshot)
        lastEarlyRecovery = snapshot.lastEarlyRecovery
    }
}

enum ScriptableExportDecision {
    static func shouldExport(
        previous: ScriptableExportFingerprint?,
        current: ScriptableExportFingerprint,
        force: Bool
    ) -> Bool {
        force || previous != current
    }
}
