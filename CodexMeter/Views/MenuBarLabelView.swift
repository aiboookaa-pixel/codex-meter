import SwiftUI

struct MenuBarLabelView: View {
    // Observe within the label: MenuBarExtra may retain its label independently
    // of the App scene, even while the popover is closed.
    @ObservedObject var service: UsageService
    @AppStorage(SettingsKeys.menuBarDisplay) private var displayMode = "both"
    @AppStorage(SettingsKeys.displayUsedPercent) private var displayUsedPercent = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: service.connectionStatus.isPositive ? "c.circle.fill" : "c.circle")
            Text(title).monospacedDigit()
        }
        .help(displayUsedPercent ? "显示已使用额度；C 为 5 小时，W 为每周" : "显示剩余额度；C 为 5 小时，W 为每周")
    }

    private var title: String {
        MenuBarLabelFormatter.title(snapshot: service.snapshot, displayMode: displayMode,
                                    displayUsedPercent: displayUsedPercent)
    }
}

enum MenuBarLabelFormatter {
    static func title(snapshot: UsageSnapshot?, displayMode: String, displayUsedPercent: Bool) -> String {
        guard let snapshot else { return "Codex …" }
        let values = [snapshot.fiveHours, snapshot.weekly].compactMap { window -> (String, Int)? in
            guard let window else { return nil }
            return (window.kind == .fiveHours ? "C" : "W", displayUsedPercent ? window.usedPercent : window.remainingPercent)
        }
        guard !values.isEmpty else { return "Codex …" }
        let title: String
        switch displayMode {
        case "codex": title = "Codex \(values[0].1)%"
        case "numbers": title = values.map { "\($0.1)%" }.joined(separator: " / ")
        case "icon": return ""
        default: title = values.map { "\($0.0) \($0.1)%" }.joined(separator: " · ")
        }
        return displayUsedPercent ? "已用 \(title)" : title
    }
}
