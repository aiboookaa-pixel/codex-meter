import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var usageService: UsageService
    @ObservedObject var scriptableSync: ScriptableSyncService
    @AppStorage(SettingsKeys.menuBarDisplay) private var displayMode = "both"
    @AppStorage(SettingsKeys.displayUsedPercent) private var displayUsedPercent = false
    @AppStorage(SettingsKeys.notificationsEnabled) private var notificationsEnabled = true
    @AppStorage(SettingsKeys.notify80) private var notify80 = true
    @AppStorage(SettingsKeys.notify95) private var notify95 = true
    @AppStorage(SettingsKeys.notifyResetExpiry) private var notifyResetExpiry = true
    @AppStorage(SettingsKeys.planningNotifications) private var planningNotifications = true
    @AppStorage(SettingsKeys.planningQuietAtNight) private var planningQuietAtNight = true
    @AppStorage(SettingsKeys.launchAtLogin) private var launchAtLogin = false
    @State private var launchAtLoginError: String?

    @State var selectedTab = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "c.circle.fill")
                    .font(.system(size: 30, weight: .semibold)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Codex Meter").font(.title3.weight(.semibold))
                    Text("设置").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(20)
            Picker("设置分类", selection: $selectedTab) {
                Text("通用").tag(0)
                Text("通知与规划").tag(1)
                Text("iPhone 同步").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 20).padding(.bottom, 8)

            Group {
                switch selectedTab {
                case 1:
                    Form {
                        notificationSection
                        planningSection
                    }
                case 2:
                    Form { syncSection }
                default:
                    Form {
                        clientSection
                        menuBarSection
                        loginSection
                    }
                }
            }
            .formStyle(.grouped)

        }
        .frame(width: 520, height: 540)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var clientSection: some View {
        Section("客户端连接") {
            Text(usageService.codexAppURL?.path ?? "未找到客户端")
                .font(.caption).lineLimit(2).foregroundStyle(.secondary)
            HStack {
                Button("选择客户端…") { usageService.chooseClientApplication() }
                Button("自动识别") { usageService.useAutomaticClientDiscovery() }
            }
            if let message = usageService.clientSelectionError {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var menuBarSection: some View {
        Section("菜单栏显示") {
            Picker("显示形式", selection: $displayMode) {
                Text("C 72% · W 81%").tag("both")
                Text("Codex 72%").tag("codex")
                Text("72% / 81%").tag("numbers")
                Text("仅图标").tag("icon")
            }
            Picker("百分比含义", selection: $displayUsedPercent) {
                Text("剩余额度").tag(false)
                Text("已使用额度（顶部标记“已用”）").tag(true)
            }
            .help("选择剩余额度时与额度面板的大数字一致。")
        }
    }

    private var notificationSection: some View {
        Section("通知") {
            Toggle("启用通知", isOn: $notificationsEnabled)
            Toggle("使用达到 80% 时提醒", isOn: $notify80).disabled(!notificationsEnabled)
            Toggle("使用达到 95% 时提醒", isOn: $notify95).disabled(!notificationsEnabled)
            Toggle("赠送重置到期前 3 天提醒", isOn: $notifyResetExpiry).disabled(!notificationsEnabled)
        }
    }

    private var planningSection: some View {
        Section("自动用量规划") {
            Toggle("根据小时／周余量提醒使用强度", isOn: $planningNotifications).disabled(!notificationsEnabled)
            Toggle("规划提醒夜间安静（22:00—08:00）", isOn: $planningQuietAtNight)
                .disabled(!notificationsEnabled || !planningNotifications)
            Text("自动按剩余时间均摊预算，周额度优先。偏离均匀进度10个百分点时建议加量或放缓。同类提醒每天每周期一次，普通提醒至少间隔2小时；周额度耗尽可立即提醒。")
                .font(.caption).foregroundStyle(.secondary)
            Text("均摊值不是任务消耗预测，也不是每小时补充额度。无需填写作息；夜间安静仅影响规划提醒。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var loginSection: some View {
        Section("登录时启动") {
            Toggle("开机后自动启动", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { enabled in setLaunchAtLogin(enabled) }
            if let launchAtLoginError { Text(launchAtLoginError).font(.caption).foregroundStyle(.red) }
        }
    }

    private var syncSection: some View {
        Section("iPhone / Scriptable") {
            Toggle("同步到 iPhone", isOn: Binding(
                get: { scriptableSync.isEnabled },
                set: { setScriptableSyncEnabled($0) }
            ))

            LabeledContent("Scriptable iCloud 文件夹") {
                HStack(spacing: 8) {
                    Text(scriptableSync.selectedDirectoryURL?.path(percentEncoded: false) ?? "未选择")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(scriptableSync.selectedDirectoryURL == nil ? .secondary : .primary)
                    Button("选择文件夹") { chooseScriptableDirectory() }
                }
            }

            LabeledContent("同步状态") {
                Label(scriptableSync.status.localizedDescription, systemImage: scriptableStatusSymbol)
                    .foregroundStyle(scriptableStatusColor)
            }
            if case let .failed(message) = scriptableSync.status {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            LabeledContent("最近导出") {
                if let date = scriptableSync.lastSuccessfulExport {
                    Text(date.formatted(date: .omitted, time: .standard))
                } else {
                    Text("尚未导出").foregroundStyle(.secondary)
                }
            }

            Button("立即同步") { usageService.syncToScriptable() }
                .disabled(!scriptableSync.isEnabled || scriptableSync.selectedDirectoryURL == nil || usageService.snapshot == nil)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do { try LaunchAtLoginService.setEnabled(enabled); launchAtLoginError = nil }
        catch { launchAtLogin = LaunchAtLoginService.isEnabled; launchAtLoginError = "无法更新登录时启动：\(error.localizedDescription)" }
    }

    private func setScriptableSyncEnabled(_ enabled: Bool) {
        scriptableSync.setEnabled(enabled)
        guard enabled else { return }
        if scriptableSync.selectedDirectoryURL == nil {
            chooseScriptableDirectory()
        } else {
            usageService.syncToScriptable()
        }
    }

    private func chooseScriptableDirectory() {
        scriptableSync.chooseDirectory { selected in
            if selected { usageService.syncToScriptable() }
        }
    }

    private var scriptableStatusSymbol: String {
        switch scriptableSync.status {
        case .normal: return "checkmark.circle.fill"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .failed: return "exclamationmark.triangle.fill"
        case .disabled, .unconfigured: return "exclamationmark.circle"
        }
    }

    private var scriptableStatusColor: Color {
        switch scriptableSync.status {
        case .normal: return .green
        case .failed: return .red
        case .syncing: return .blue
        case .disabled, .unconfigured: return .orange
        }
    }
}
