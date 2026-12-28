import AppKit
import RawkiveCore
import Sparkle
import SwiftUI
import UserNotifications

@main
struct RawkiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    var body: some Scene {
        // The window and the menu bar icon belong to AppDelegate. SwiftUI only needs a scene to attach the menus to.
        Settings { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L("Settings…", "Einstellungen …")) { model.page = .settings; model.showWindow() }.keyboardShortcut(",")
            }
            CommandMenu(L("Go", "Gehe zu")) {
                Button("Import") { model.page = model.sessions.first(where: \.volume.isCard).map { .card($0.id) } ?? .home; model.showWindow() }.keyboardShortcut("1")
                Button(L("Templates", "Vorlagen")) { model.page = .profiles; model.showWindow() }.keyboardShortcut("2")
                Button(L("History", "Verlauf")) { model.page = .history; model.showWindow() }.keyboardShortcut("3")
                Divider()
                Button(L("Eject Card", "Karte auswerfen")) {
                    if case .card(let id) = model.page, let s = model.sessions.first(where: { $0.id == id }), s.mounted, !s.isBusy { Task { await s.eject() } }
                }.keyboardShortcut("e")
            }
            CommandGroup(replacing: .help) {
                Button(L("Rawkive on GitHub", "Rawkive auf GitHub")) { NSWorkspace.shared.open(Links.source) }
                Button(L("Report a Problem…", "Problem melden …")) { NSWorkspace.shared.open(Links.report) }
            }
            CommandGroup(after: .appInfo) {
                if Updates.shared.isAvailable {
                    Button(L("Check for Updates…", "Nach Updates suchen …")) { Updates.shared.check() }
                }
            }
        }
    }
}

/// Automatic updates through Sparkle. Off in builds without an update address.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate {
    static let shared = Updates()
    private var controller: SPUStandardUpdaterController?
    /// Installs a downloaded update and starts Rawkive again.
    private var pending: (() -> Void)?
    var isAvailable: Bool { controller != nil }

    private override init() {
        super.init()
        func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        controller = value("SUFeedURL").isEmpty || value("SUPublicEDKey").isEmpty ? nil
            : SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    }
    /// Rawkive runs in the background for weeks, so waiting for "Quit" would delay updates forever.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock block: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated {
            pending = block
            installWhenIdle()
        }
        return true
    }

    /// Installs only while no window is open and no card is being worked on.
    func installWhenIdle() {
        guard let install = pending else { return }
        if NSApp.windows.contains(where: { $0.isVisible && ($0.styleMask.contains(.titled) || $0 is CardPanel) }) || AppModel.shared.isBusy {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.installWhenIdle() }
            return
        }
        pending = nil
        UserDefaults.standard.set(true, forKey: "startQuietly")
        install()
    }

    func check() { controller?.checkForUpdates(nil) }
    var automatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
    var installs: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private var window: NSWindow?
    private let menuBar = MenuBar()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel.shared
        model.showWindow = { [weak self] in self?.show() }
        model.showPanel = { [weak self] session in
            guard let self else { return }
            // The big window is enough if the user is already looking at it.
            if !model.settings.onboarded || (NSApp.isActive && window?.isVisible == true) { show() } else { menuBar.show(session) }
        }
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        _ = Updates.shared
        model.start()
        if ProcessInfo.processInfo.environment["RAWKIVE_DATA"] == nil {
            Task.detached(priority: .utility) { OldPlugIn.remove(from: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) }
        }
        // Before the setup is done, the window always opens.
        if startedQuietly || model.mac.startHidden, model.settings.onboarded { rest() } else { show() }
    }

    /// True after login and after an update in the background.
    private var startedQuietly: Bool {
        let updated = UserDefaults.standard.bool(forKey: "startQuietly")
        UserDefaults.standard.removeObject(forKey: "startQuietly")
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        return updated || login || CommandLine.arguments.contains("--background")
    }

    func windowWillClose(_ notification: Notification) { rest() }

    /// Without a window only the icons remain that are switched on.
    private func rest() { NSApp.setActivationPolicy(AppModel.shared.mac.dockIcon ? .regular : .accessory) }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Rawkive"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: .darkAqua)
            w.backgroundColor = NSColor(Theme.bg)
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: RootView().environment(AppModel.shared).rawkiveLook().ignoresSafeArea())
            w.setContentSize(NSSize(width: 1280, height: 800))
            w.center()
            w.setFrameAutosaveName("Main2")
            w.delegate = self
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // macOS may refuse to activate a background app. The window still has to come forward.
        window?.orderFrontRegardless()
        menuBar.hide()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The small window does not count. Without the menu bar icon this is the only way in.
        if window?.isVisible != true { show() }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppModel.shared.isBusy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L("Rawkive is still working", "Rawkive arbeitet noch")
        alert.informativeText = L("Files that are already verified stay. The rest is not copied.", "Bereits geprüfte Dateien bleiben erhalten. Der Rest wird nicht kopiert.")
        alert.addButton(withTitle: L("Keep Working", "Weiterarbeiten"))
        alert.addButton(withTitle: L("Quit Anyway", "Trotzdem beenden"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { show() }
    }
}
