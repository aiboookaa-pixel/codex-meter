import SwiftUI
import OSLog

@main
struct CodexMeterApp: App {
    @StateObject private var usageService: UsageService
    @StateObject private var scriptableSync: ScriptableSyncService
    @StateObject private var windows: WindowCoordinator

    init() {
        let isTesting = NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let defaults = isTesting ? UserDefaults(suiteName: "CodexMeter.TestHost.\(UUID().uuidString)")! : .standard
        let sync = ScriptableSyncService(defaults: defaults)
        let service = UsageService(cache: CacheService(defaults: defaults), scriptableSync: sync)
        _scriptableSync = StateObject(wrappedValue: sync)
        _usageService = StateObject(wrappedValue: service)
        _windows = StateObject(wrappedValue: WindowCoordinator { page in
            switch page {
            case .settings: return AnyView(SettingsView(usageService: service, scriptableSync: sync))
            case .earlyRecoveryHistory: return AnyView(EarlyRecoveryHistoryView(service: service))
            case .resetCredits: return AnyView(ResetCreditsView(service: service))
            }
        })
        if !isTesting {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
            Logger(subsystem: "com.codexmeter.app", category: "Lifecycle")
                .notice("Meter started, version \(version, privacy: .public)")
            LaunchAtLoginService.applySavedPreference()
            service.start()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            UsagePopoverView(service: usageService, windows: windows)
        } label: {
            MenuBarLabelView(service: usageService)
        }
        .menuBarExtraStyle(.window)

        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { windows.show(.settings) }
                    .keyboardShortcut(",")
            }
        }
    }
}
