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
        // Before the setup is done, the window always opens.
        if startedQuietly, model.settings.onboarded { NSApp.setActivationPolicy(.accessory) } else { show() }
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

    /// Without a window only the menu bar icon remains.
    func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Rawkive"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: RootView().environment(AppModel.shared))
            w.setContentSize(NSSize(width: 920, height: 680))
            w.center()
            w.setFrameAutosaveName("Main")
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
        if !flag { show() }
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
