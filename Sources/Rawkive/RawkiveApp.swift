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
        MenuBarExtra("Rawkive", systemImage: "sdcard") {
            ForEach(model.sessions.filter { $0.volume.isCard && $0.mounted }) { session in
                Button("\(session.volume.name): \(session.newFiles) \(L("new", "neu"))") {
                    model.page = .card(session.id); model.showWindow()
                }
            }
            Divider()
            Button(L("Open Rawkive", "Rawkive öffnen")) { model.showWindow() }
            if Updates.shared.isAvailable {
                Button(L("Check for Updates…", "Nach Updates suchen …")) { Updates.shared.check() }
            }
            Divider()
            Button(L("Quit Rawkive", "Rawkive beenden")) { NSApp.terminate(nil) }
        }
        .commands {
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
final class Updates {
    static let shared = Updates()
    private let controller: SPUStandardUpdaterController?
    var isAvailable: Bool { controller != nil }

    private init() {
        func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
        controller = value("SUFeedURL").isEmpty || value("SUPublicEDKey").isEmpty ? nil
            : SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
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
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel.shared
        model.showWindow = { [weak self] in self?.show() }
        if Bundle.main.bundleIdentifier != nil { UNUserNotificationCenter.current().delegate = self }
        _ = Updates.shared
        model.start()
        show()
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Rawkive"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: MainView().environment(AppModel.shared))
            w.setContentSize(NSSize(width: 920, height: 680))
            w.center()
            w.setFrameAutosaveName("Main")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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
