import AppKit
import SwiftUI
import os

/// Owns auxiliary windows directly; no SwiftUI scene lookup or view attachment is required.
@MainActor
final class WindowCoordinator: NSObject, ObservableObject, NSWindowDelegate {
    enum Page: String, CaseIterable {
        case settings
        case earlyRecoveryHistory
        case resetCredits

        var title: String {
            switch self {
            case .settings: return "Codex Meter 设置"
            case .earlyRecoveryHistory: return "提前恢复记录"
            case .resetCredits: return "赠送全量重置"
            }
        }

        var size: NSSize {
            switch self {
            case .settings: return NSSize(width: 520, height: 540)
            case .earlyRecoveryHistory: return NSSize(width: 560, height: 440)
            case .resetCredits: return NSSize(width: 380, height: 320)
            }
        }
    }

    private let content: (Page) -> AnyView
    private let persistWindowFrames: Bool
    private var controllers: [Page: NSWindowController] = [:]
    private var previousActivationPolicy: NSApplication.ActivationPolicy?
    private var pendingPage: Page?
    private var activationObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: "com.codexmeter.app", category: "WindowCoordinator")

    init(persistWindowFrames: Bool = true, content: @escaping (Page) -> AnyView) {
        self.content = content
        self.persistWindowFrames = persistWindowFrames
        super.init()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.finishPendingPresentation() }
        }
    }

    deinit {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    func window(for page: Page) -> NSWindow {
        if let window = controllers[page]?.window { return window }
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if page == .earlyRecoveryHistory { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: page.size),
                              styleMask: style, backing: .buffered, defer: false)
        window.title = page.title
        window.identifier = NSUserInterfaceItemIdentifier("codexMeter.\(page.rawValue)")
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentViewController = NSHostingController(rootView: content(page))
        window.setContentSize(page.size)
        if page == .earlyRecoveryHistory { window.contentMinSize = NSSize(width: 520, height: 320) }
        if persistWindowFrames {
            let name = "CodexMeter.\(page.rawValue)"
            if !window.setFrameUsingName(name) { window.center() }
            window.setFrameAutosaveName(name)
        }
        window.delegate = self
        controllers[page] = NSWindowController(window: window)
        return window
    }

    func show(_ page: Page) {
        let window = window(for: page)
        pendingPage = page
        if previousActivationPolicy == nil { previousActivationPolicy = NSApp.activationPolicy() }
        // Auxiliary pages need normal application focus. The menu-bar-only
        // policy is restored when the last auxiliary window closes.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        controllers[page]?.showWindow(nil)
        bringForward(window, page: page)
        // Finish after the menu action and activation-policy change have returned.
        DispatchQueue.main.async { [weak self] in self?.finishPendingPresentation() }
    }

    private func finishPendingPresentation() {
        guard let page = pendingPage, let window = controllers[page]?.window, window.isVisible else { return }
        bringForward(window, page: page)
        if NSApp.isActive && window.isKeyWindow { pendingPage = nil }
    }

    private func bringForward(_ window: NSWindow, page: Page) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        logger.notice("Page foreground: \(page.rawValue, privacy: .public) active=\(NSApp.isActive) key=\(window.isKeyWindow) visible=\(window.isVisible)")
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        if let pendingPage, controllers[pendingPage]?.window === closingWindow { self.pendingPage = nil }
        let hasOtherWindow = controllers.values.contains {
            guard let window = $0.window, window !== closingWindow else { return false }
            return window.isVisible || window.isMiniaturized
        }
        guard !hasOtherWindow, let previousActivationPolicy else { return }
        NSApp.setActivationPolicy(previousActivationPolicy)
        self.previousActivationPolicy = nil
    }
}
