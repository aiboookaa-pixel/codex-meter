import SwiftUI
import Combine

struct UsageCardView: View {
    let kind: UsageWindowKind
    let window: UsageWindow?
    let isCached: Bool
    var syncedAt: Date? = nil
    var compact: Bool = false
    var lastEarlyRecovery: Date? = nil
    var discoveredAfterGap = false
    @State private var now = Date.now
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var accent: Color {
        if needsUpdate { return .secondary }
        if let window, window.usedPercent >= 95 { return .red }
        if let window, window.usedPercent >= 80 { return .orange }
        return kind == .fiveHours ? .green : .blue
    }

    private var needsUpdate: Bool {
        (window?.resetsAt ?? .distantFuture) <= now || now.timeIntervalSince(syncedAt ?? now) > 300
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(spacing: 4) {
                Label(kind.title, systemImage: kind == .fiveHours ? "clock" : "calendar")
                    .font(.system(size: compact ? 12 : 14, weight: .semibold))
                Spacer(minLength: 0)
                if (isCached || needsUpdate) && window != nil {
                    Text(needsUpdate ? "待更新" : "缓存").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }
            if let window {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(window.remainingPercent)")
                        .font(.system(size: compact ? 29 : 38, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                    Text("%").font(.system(size: compact ? 16 : 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(accent)
                    Text("剩余").font(.caption).foregroundStyle(.secondary).padding(.leading, 4)
                }
                .monospacedDigit()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(kind.title)，剩余百分之\(window.remainingPercent)")

                HStack {
                    Text("已使用").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(window.usedPercent)%").monospacedDigit()
                }
                .font(.caption)
                ProgressView(value: Double(window.remainingPercent), total: 100)
                    .tint(accent)
                    .accessibilityLabel("\(kind.title)剩余额度")
                    .accessibilityValue("百分之\(window.remainingPercent)")
                    .help("进度条表示剩余额度")

                VStack(alignment: .leading, spacing: 3) {
                    Text("重置：\(window.remainingText(now: now))")
                        .font(.caption).fontWeight(.medium)
                    Text(window.absoluteResetText())
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前不可用").font(.headline)
                    Text("等待真实额度数据").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 80 : 108, alignment: .leading)
            }
            Spacer(minLength: 0)
            Divider()
            HStack(spacing: 4) {
                Text(discoveredAfterGap ? "发现恢复" : "提前恢复").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(lastEarlyRecovery.map { $0.formatted(date: .numeric, time: .shortened) } ?? "暂无记录")
                    .monospacedDigit()
            }
            .font(.caption2)
            .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(MeterCardSurface(padding: compact ? 9 : 12))
        .onReceive(ticker) { now = $0 }
    }
}

/// A shared native surface keeps the quota and supporting cards visually aligned.
struct MeterCardSurface: ViewModifier {
    var padding: CGFloat = 12

    func body(content: Content) -> some View {
        content.padding(padding)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.07), lineWidth: 1))
    }
}
