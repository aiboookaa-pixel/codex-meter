import AppKit
import SwiftUI

struct UsagePopoverView: View {
  @ObservedObject var service: UsageService
  let windows: WindowCoordinator
  @State private var hoveringGift = false
  private var isCached: Bool {
    service.snapshot?.isCached == true || service.connectionStatus != .connected
  }

  static let panelWidth: CGFloat = 380

  var body: some View {
    VStack(spacing: 7) {
      HStack {
        HStack(spacing: 8) {
          Image(systemName: "c.circle.fill")
            .font(.system(size: 22, weight: .semibold))
            .accessibilityHidden(true)
          Text("Codex Meter").font(.system(size: 17, weight: .bold))
        }
        Spacer()
        Button {
          windows.show(.settings)
        } label: {
          Image(systemName: "gearshape").font(.system(size: 15))
            .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .help("设置").accessibilityLabel("打开设置")
        Menu {
          Button {
            windows.show(.earlyRecoveryHistory)
          } label: {
            Label("提前恢复记录", systemImage: "clock.arrow.circlepath")
          }
          Button {
            Task { await service.reconnect() }
          } label: {
            Label("重新连接", systemImage: "bolt.horizontal.circle")
          }
          Divider()
          Button {
            restartApplication()
          } label: {
            Label("重新启动 Codex Meter", systemImage: "arrow.clockwise.circle")
          }
          Button {
            NSApplication.shared.terminate(nil)
          } label: {
            Label("退出 Codex Meter", systemImage: "power")
          }
        } label: {
          Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
            .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("更多操作").accessibilityLabel("更多操作")
      }
      HStack(alignment: .top, spacing: 7) {
        UsageCardView(kind: .fiveHours, window: service.snapshot?.fiveHours, isCached: isCached, syncedAt: service.snapshot?.fiveHourSync, compact: true,
                      lastEarlyRecovery: service.snapshot?.lastEarlyRecovery?.fiveHour,
                      discoveredAfterGap: service.earlyRecoveryRecords.first { $0.kind == .fiveHours }?.acrossGap == true)
          .frame(maxWidth: .infinity)
        UsageCardView(kind: .weekly, window: service.snapshot?.weekly, isCached: isCached, syncedAt: service.snapshot?.weeklySync, compact: true,
                      lastEarlyRecovery: service.snapshot?.lastEarlyRecovery?.weekly,
                      discoveredAfterGap: service.earlyRecoveryRecords.first { $0.kind == .weekly }?.acrossGap == true)
          .frame(maxWidth: .infinity)
      }
      .fixedSize(horizontal: false, vertical: true)
      TimelineView(.periodic(from: .now, by: 30)) { context in
        let plan = UsagePlan.make(snapshot: service.snapshot, now: context.date,
                                  connected: service.connectionStatus == .connected || service.connectionStatus == .refreshing)
        VStack(alignment: .leading, spacing: 5) {
          HStack {
            Label("自动规划", systemImage: "gauge.with.dots.needle.50percent")
              .font(.subheadline.weight(.semibold))
            Spacer()
            Text(plan.title).font(.caption.weight(.medium))
              .foregroundStyle(planColor(plan.state))
          }
          Text(plan.reason).font(.caption).fixedSize(horizontal: false, vertical: true)
          if let daily = plan.weeklyBudgetNext24Hours, let hourly = plan.shortBudgetNextHour {
            HStack(spacing: 12) {
              budgetColumn("未来24小时 · 周预算", value: daily)
              Divider()
              budgetColumn("未来1小时 · 短时上限", value: hourly)
            }
            .fixedSize(horizontal: false, vertical: true)
            .help("不足 24／1 小时则计算到重置前。均摊预算以周额度为先。")
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(MeterCardSurface(padding: 9))
      }
      if let snapshot = service.snapshot, let count = snapshot.fullResetAvailableCount {
        Button {
          hoveringGift = false
          windows.show(.resetCredits)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "gift").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
              let credits = snapshot.sortedAvailableResetCredits
              HStack(spacing: 6) {
                Text(credits.contains(where: { ($0.expiryDate ?? .distantFuture) <= Date.now }) ? "赠送全量重置 · 次数待核对" : "赠送全量重置 · \(count) 次可用").fontWeight(.semibold)
                if credits.count > 3 {
                  Text("另有 \(credits.count - 3) 条").foregroundStyle(.secondary)
                }
              }
              .font(.caption)
              if count > 0 {
                if snapshot.isCheckingResetDetails == true && !isCached {
                  Text(snapshot.resetDetailsAreCached == true ? "上次记录 · 正在核对" : "正在核对赠送日期")
                    .font(.caption2).foregroundStyle(.secondary)
                } else if isCached || snapshot.resetDetailsAreCached == true {
                  Text("上次记录").font(.caption2).foregroundStyle(.secondary)
                }
                if credits.isEmpty && snapshot.isCheckingResetDetails != true {
                  Text("日期详情暂不可用").font(.caption2).foregroundStyle(.secondary)
                }
                GiftExpiryRows(credits: credits, expanded: hoveringGift)
              }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
          }
          .modifier(MeterCardSurface(padding: 9))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringGift = $0 }
        .onDisappear { hoveringGift = false }
        .accessibilityHint("点击查看完整赠送清单")
      }
      Divider()
      HStack(spacing: 8) {
        if service.connectionStatus == .refreshing {
          ProgressView().controlSize(.mini)
        } else {
          Circle().fill(service.connectionStatus.isPositive ? .green : .orange)
            .frame(width: 7, height: 7).accessibilityHidden(true)
        }
        Text(service.connectionStatus.localizedDescription).font(.caption.weight(.medium))
        Spacer()
        if let date = service.snapshot?.oldestQuotaSync {
          Group {
            if isCached { Text("缓存于 ") + Text(date, style: .relative) + Text("前") }
            else { Text("额度更新 \(date.formatted(date: .omitted, time: .standard))") }
          }.monospacedDigit()
            .foregroundStyle(.secondary)
            .font(.caption)
        }
      }
      if service.connectionStatus == .cached && service.connectionDetail == nil {
        Text("当前显示上次成功数据。网络恢复后会自动重连，也可以点击“重新连接”。")
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if let detail = service.connectionDetail {
        Text(detail).font(.caption).foregroundStyle(.secondary)
          .lineLimit(2).help(detail)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      HStack(spacing: 8) {
        Button {
          Task { await service.refresh(forceScriptableExport: true) }
        } label: {
          Label(service.connectionStatus == .refreshing ? "刷新中…" : "刷新", systemImage: "arrow.clockwise")
            .frame(maxWidth: .infinity)
        }
        .keyboardShortcut("r")
        .disabled(service.snapshot == nil && service.connectionStatus == .refreshing)
        .buttonStyle(.borderedProminent)
        Button {
          Task { await service.reconnect() }
        } label: {
          Label("重新连接", systemImage: "bolt.horizontal.circle")
            .frame(maxWidth: .infinity)
        }
        Button {
          service.openCodex()
        } label: {
          Label("打开 ChatGPT", systemImage: "arrow.up.forward.app")
            .frame(maxWidth: .infinity)
        }
        .disabled(service.codexAppURL == nil)
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(11)
    .frame(width: Self.panelWidth)
    .background(.regularMaterial)
  }

  private func planColor(_ state: UsagePlan.State) -> Color {
    switch state {
    case .balanced: return .green
    case .increase, .useWindow, .finishWeek: return .blue
    case .slowDown, .waitShort: return .orange
    case .exhausted: return .red
    case .unavailable: return .secondary
    }
  }

  private func budgetColumn(_ title: String, value: Double) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).font(.caption2).foregroundStyle(.secondary)
      Text("\(UsagePlan.number(value)) 个百分点")
        .font(.caption.weight(.semibold)).monospacedDigit()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func restartApplication() {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
      _, error in
      guard error == nil else { return }
      NSApplication.shared.terminate(nil)
    }
  }
}

private extension RateLimitResetCredit {
  var expiryBadge: String? {
    switch expiryUrgency() {
    case .today: return "今天到期"
    case .withinThreeDays: return "3 天内"
    case .withinWeek: return "7 天内"
    case .expired: return "已到期"
    case .normal: return nil
    }
  }

  var expiryColor: Color {
    switch expiryUrgency() {
    case .today: return .red
    case .withinThreeDays: return .orange
    case .withinWeek: return .yellow
    case .expired: return .secondary
    case .normal: return .primary
    }
  }
}

struct GiftExpiryRows: View {
  let credits: [RateLimitResetCredit]
  let expanded: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      rows(indices: 0..<min(3, credits.count))
      if expanded && credits.count > 3 {
        if credits.count <= 6 {
          rows(indices: 3..<credits.count)
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 2) { rows(indices: 3..<credits.count) }
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .frame(height: 62)
        }
      }
    }
    .font(.caption2)
  }

  private func rows(indices: Range<Int>) -> some View {
    ForEach(indices, id: \.self) { index in
      let credit = credits[index]
      HStack(spacing: 6) {
        Text("赠送 \(index + 1)").foregroundStyle(.secondary)
        if let date = credit.expiryDate {
          Text(date.formatted(date: .numeric, time: .shortened)).monospacedDigit()
          if let badge = credit.expiryBadge {
            Text(badge)
              .font(.caption2.weight(.semibold))
              .padding(.horizontal, 5)
              .background(credit.expiryColor.opacity(0.16), in: Capsule())
          } else {
            Text("到期")
          }
        } else {
          Text("未提供到期时间").foregroundStyle(.secondary)
        }
      }
      .foregroundStyle(credit.expiryColor)
    }
  }
}

struct ResetCreditsView: View {
  @ObservedObject var service: UsageService

  var body: some View {
    let snapshot = service.snapshot
    let credits = snapshot?.sortedAvailableResetCredits ?? []
    let live = service.connectionStatus == .connected && snapshot?.isCached == false
    VStack(alignment: .leading, spacing: 8) {
      if let count = snapshot?.fullResetAvailableCount {
        Text(credits.contains(where: { ($0.expiryDate ?? .distantFuture) <= Date.now }) ? "次数待核对" : "\(count) 次可用").font(.headline)
      }
      if snapshot?.isCheckingResetDetails == true && live {
        Text("正在核对赠送日期").font(.caption).foregroundStyle(.secondary)
      }
      if snapshot?.resetDetailsAreCached == true || (!live && !credits.isEmpty) {
        Text("以下日期为上次记录").font(.caption).foregroundStyle(.secondary)
      }
      if let date = snapshot?.resetDetailsLastSuccessfulSync {
        Text("上次核对 \(date.formatted(date: .numeric, time: .shortened))")
          .font(.caption).foregroundStyle(.secondary)
      }
      if credits.isEmpty {
        Text(snapshot?.fullResetAvailableCount == 0 ? "暂无赠送重置" : "日期详情暂不可用")
          .font(.callout).foregroundStyle(.secondary)
        Spacer()
      } else {
        List(Array(credits.enumerated()), id: \.offset) { index, credit in
          VStack(alignment: .leading, spacing: 3) {
            Text("赠送 \(index + 1) · \(credit.expiryText())").fontWeight(.medium)
              .foregroundStyle(credit.expiryColor)
            Text("发放 \(credit.grantedDate.formatted(date: .numeric, time: .shortened))")
            if let expiry = credit.expiryDate {
              Text("到期 \(expiry.formatted(date: .numeric, time: .shortened))")
                .foregroundStyle(credit.expiryColor)
            }
          }
          .font(.callout).padding(.vertical, 4)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

struct EarlyRecoveryHistoryView: View {
  @ObservedObject var service: UsageService

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("提前恢复记录").font(.title2).fontWeight(.semibold)
        Spacer()
        Text("最近 \(service.earlyRecoveryRecords.count) 条 / 最多 200 条")
          .font(.caption).foregroundStyle(.secondary)
      }
      Text("时间为本机发现额度恢复的时刻。断线后仅在额度提前恢复、赠送次数减少且能排除自然到期时补记。实际用券时间未知。")
        .font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      if service.earlyRecoveryRecords.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: "clock.arrow.circlepath").font(.largeTitle).foregroundStyle(.secondary)
          Text("暂无提前恢复记录").font(.headline)
          Text("检测到提前恢复后，这里会显示观察区间和额度变化。")
            .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        List(service.earlyRecoveryRecords) { record in
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text(record.kind.title).fontWeight(.semibold)
              Spacer()
              Text((record.acrossGap == true ? "恢复连接时发现 " : "") + record.observedAt.formatted(date: .numeric, time: .shortened)).monospacedDigit()
            }
            Text("剩余 \(record.previousRemainingPercent)% → \(record.remainingAfterRecovery)%")
            Text("原定重置：\(record.scheduledResetAt.formatted(date: .numeric, time: .shortened))")
              .font(.caption).foregroundStyle(.secondary)
            Text("观察区间：\(record.previousObservedAt.formatted(date: .numeric, time: .shortened)) 至 \(record.observedAt.formatted(date: .numeric, time: .shortened))")
              .font(.caption).foregroundStyle(.secondary)
          }.padding(.vertical, 5)
        }
      }
    }
    .padding(18)
    .frame(minWidth: 520, minHeight: 360)
  }
}
