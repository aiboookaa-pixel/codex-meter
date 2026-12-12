import Foundation

/// A time-based budget, not a prediction of task cost or hourly replenishment.
struct UsagePlan: Codable, Equatable {
    enum State: String, Codable {
        case balanced, increase, slowDown, useWindow, finishWeek, waitShort, exhausted, unavailable

        var title: String {
            switch self {
            case .balanced: return "保持节奏"
            case .increase: return "可以加量"
            case .slowDown: return "建议放缓"
            case .useWindow: return "可利用当前窗口"
            case .finishWeek: return "安排本周收尾"
            case .waitShort: return "短时额度偏低"
            case .exhausted: return "周额度已用尽"
            case .unavailable: return "等待最新额度"
            }
        }
    }

    let state: State
    let reason: String
    let weeklyRemaining: Int?
    let shortRemaining: Int?
    let weeklyBudgetNext24Hours: Double?
    let shortBudgetNextHour: Double?
    let weeklyReset: Date?
    let shortReset: Date?
    let generatedAt: Date

    var title: String { state.title }
    var isActionable: Bool { state != .balanced && state != .unavailable }
    var budgetText: String {
        guard let week = weeklyBudgetNext24Hours, let hour = shortBudgetNextHour else {
            return "取得有效的两个额度窗口后自动规划"
        }
        return "未来24小时周预算约 \(Self.number(week)) 个百分点；未来1小时短时参考上限 \(Self.number(hour)) 个百分点"
    }
    var notificationText: String {
        "5小时剩余 \(shortRemaining ?? 0)% · 周剩余 \(weeklyRemaining ?? 0)%。\(reason) \(budgetText)。"
    }
    static func number(_ value: Double) -> String { String(format: "%.1f", value) }

    static func make(snapshot: UsageSnapshot?, now: Date = .now, connected: Bool = true) -> Self {
        let five = snapshot?.fiveHours
        let week = snapshot?.weekly
        func result(_ state: State, _ reason: String, _ daily: Double? = nil, _ hourly: Double? = nil) -> Self {
            Self(state: state, reason: reason, weeklyRemaining: week?.remainingPercent,
                 shortRemaining: five?.remainingPercent, weeklyBudgetNext24Hours: daily,
                 shortBudgetNextHour: hourly, weeklyReset: week?.resetsAt,
                 shortReset: five?.resetsAt, generatedAt: now)
        }
        guard connected, let snapshot, !snapshot.isCached,
              (0...300).contains(now.timeIntervalSince(snapshot.oldestQuotaSync)),
              let five, let week, let shortReset = five.resetsAt, let weeklyReset = week.resetsAt,
              let shortDuration = five.windowDurationMinutes, let weekDuration = week.windowDurationMinutes,
              shortDuration > 0, weekDuration > 0 else {
            return result(.unavailable, "数据不完整或已超过5分钟，暂停规划提醒。")
        }
        let shortSeconds = shortReset.timeIntervalSince(now)
        let weekSeconds = weeklyReset.timeIntervalSince(now)
        guard shortSeconds > 0, weekSeconds > 0,
              shortSeconds <= Double(shortDuration) * 60 + 60,
              weekSeconds <= Double(weekDuration) * 60 + 60 else {
            return result(.unavailable, "窗口已到重置时间或时间异常，等待客户端确认新额度。")
        }
        let daily = Double(week.remainingPercent) * min(1, 86_400 / weekSeconds)
        let hourly = Double(five.remainingPercent) * min(1, 3_600 / shortSeconds)
        let expectedRemaining = min(100, 100 * weekSeconds / (Double(weekDuration) * 60))
        let deviation = Double(week.remainingPercent) - expectedRemaining
        if week.remainingPercent == 0 {
            return result(.exhausted, "等待周额度重置；短时窗口重置不会恢复周额度。", daily, hourly)
        }
        if five.remainingPercent <= 10 {
            return result(.waitShort, "先完成必要收尾，大任务等5小时窗口重置后再安排。", daily, hourly)
        }
        if deviation <= -10 || (week.remainingPercent <= 5 && weekSeconds > 21_600) {
            return result(.slowDown, "周额度消耗快于按时间均摊的进度，优先必要任务。", daily, hourly)
        }
        if weekSeconds <= 86_400 {
            return result(.finishWeek, "周额度将在24小时内重置，可分批完成积压任务和收尾。", daily, hourly)
        }
        if shortSeconds <= 3_600 && five.remainingPercent >= 30 {
            return result(.useWindow, "短时窗口将在1小时内重置且余量较多，可在周预算内追加任务。", daily, hourly)
        }
        if deviation >= 10 {
            return result(.increase, "周余额高于按时间均摊的进度，可增加有价值的任务。", daily, hourly)
        }
        return result(.balanced, "周用量接近按时间均摊的进度，按需推进当前任务。", daily, hourly)
    }
}

/// Persist only successful deliveries; normal/unknown states never notify.
struct PlanningNotificationState: Codable, Equatable {
    var delivered: [String: Date] = [:]
    var lastDelivery: Date?

    func key(for plan: UsagePlan, now: Date, calendar: Calendar) -> String {
        let day = Int(calendar.startOfDay(for: now).timeIntervalSince1970)
        let week = Int(plan.weeklyReset?.timeIntervalSince1970 ?? 0)
        let short = [.waitShort, .useWindow].contains(plan.state)
            ? Int(plan.shortReset?.timeIntervalSince1970 ?? 0) : 0
        return "\(week).\(short).\(day).\(plan.state.rawValue)"
    }

    func shouldNotify(_ plan: UsagePlan, now: Date, calendar: Calendar = .current, quietAtNight: Bool = true) -> Bool {
        guard plan.isActionable, (0...300).contains(now.timeIntervalSince(plan.generatedAt)),
              let shortReset = plan.shortReset, shortReset > now,
              let weeklyReset = plan.weeklyReset, weeklyReset > now else { return false }
        let hour = calendar.component(.hour, from: now)
        guard !quietAtNight || (8..<22).contains(hour) else { return false }
        guard delivered[key(for: plan, now: now, calendar: calendar)] == nil else { return false }
        // Exhaustion may bypass the cooldown once; other state changes wait two hours.
        if plan.state != .exhausted, let lastDelivery, now.timeIntervalSince(lastDelivery) < 7_200 { return false }
        return true
    }

    mutating func record(_ plan: UsagePlan, now: Date, calendar: Calendar = .current) {
        delivered = delivered.filter { now.timeIntervalSince($0.value) < 8 * 86_400 }
        delivered[key(for: plan, now: now, calendar: calendar)] = now
        lastDelivery = now
    }
}
