import AppKit
import RawkiveCore
import SwiftUI
import UserNotifications

@MainActor @Observable
final class AppModel {
    enum Page: Hashable { case card(UUID), profiles, history, settings }

    static let shared = AppModel()

    var sessions: [CardSession] = []
    var page: Page = .settings
    var profiles: [Profile] { didSet { if profiles != oldValue { save(profiles, "profiles") } } }
    var settings: AppSettings { didSet { if settings != oldValue { save(settings, "settings") } } }
    private(set) var history: [HistoryEntry]
    private(set) var known: [String: String]
    var storeError: String?

    @ObservationIgnored let store = Store.standard
    @ObservationIgnored var showWindow: () -> Void = {}
    @ObservationIgnored var showPanel: (CardSession) -> Void = { _ in }

    init() {
        settings = store.load(AppSettings.self, "settings") ?? AppSettings()
        history = store.load([HistoryEntry].self, "history") ?? []
        known = store.load([String: String].self, "copied") ?? [:]
        let saved = store.load([Profile].self, "profiles") ?? []
        profiles = saved.isEmpty ? Self.starterProfiles() : saved
    }

    static func starterProfiles() -> [Profile] {
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Rawkive").path
        func make(_ name: String, _ devices: Set<DeviceKind>, _ levels: [FolderLevel]) -> Profile {
            var p = Profile(name: name, typeFolders: starterFolders())
            p.autoDevices = devices; p.levels = levels; p.basePath = base
            return p
        }
        return [
            make(L("Standard", "Standard"), [], [.project, .type]),
            make(L("Camera", "Kamera"), [.camera], [.project, .type]),
            make(L("Drone", "Drohne"), [.drone], [.project, .device, .type]),
            make(L("360° camera", "360°-Kamera"), [.spherical], [.project, .type]),
            make(L("Action cam", "Actioncam"), [.actionCam], [.project, .device, .type]),
        ]
    }

    static func starterFolders() -> [TypeFolder] {
        [TypeFolder(name: L("Photos", "Fotos"), categories: [.photo]), TypeFolder(name: "RAW", categories: [.raw]),
         TypeFolder(name: "Videos", categories: [.video]), TypeFolder(name: "360", categories: [.spherical]),
         TypeFolder(name: "Audio", categories: [.audio])]
    }

    var defaultProfile: Profile { profiles.first { $0.id == settings.defaultProfile } ?? profiles[0] }
    var isBusy: Bool { sessions.contains(where: \.isBusy) }

    // MARK: Volumes

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { AppModel.shared.mounted(url, live: true) }
        }
        center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { AppModel.shared.unmounted(url) }
        }
        for url in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? [] {
            mounted(url, live: false)
        }
    }

    private func mounted(_ url: URL, live: Bool) {
        guard let volume = Volume(url), !sessions.contains(where: { $0.mounted && $0.volume.url.path == url.path }) else { return }
        sessions.removeAll { !$0.mounted && $0.volume.id == volume.id }
        let session = CardSession(volume: volume, model: self)
        sessions.append(session)
        if volume.isCard, !isBusy { page = .card(session.id) }
        guard volume.isCard else { return }
        Task {
            await session.scan(first: true)
            guard live, session.phase == .ready else { return }
            switch settings.insertAction {
            case .nothing: break
            case .panel: showPanel(session)
            case .window: showWindow()
            case .notification:
                notify(title: volume.name, text: L("\(session.newFiles) new files, \(bytes(session.newBytes))", "\(session.newFiles) neue Dateien, \(bytes(session.newBytes))"), always: true)
            case .copy:
                // Deleting always needs a click.
                if session.job.deleteAfterCopy || session.preview.problem != nil { showPanel(session) } else { await session.copy() }
            }
        }
    }

    private func unmounted(_ url: URL) {
        guard let session = sessions.first(where: { $0.mounted && $0.volume.url.path == url.path }) else { return }
        session.mounted = false
        // Keep the result readable after the card has been ejected.
        if session.result == nil, !session.isBusy { dismiss(session) }
    }

    func dismiss(_ session: CardSession) {
        sessions.removeAll { $0.id == session.id }
        if page == .card(session.id) { page = sessions.first(where: \.volume.isCard).map { .card($0.id) } ?? .settings }
    }

    // MARK: Data

    private func save<T: Encodable>(_ value: T, _ name: String) {
        do { try store.save(value, name); storeError = nil } catch { storeError = error.localizedDescription }
    }

    func saveJob(_ job: Profile) {
        if let i = profiles.firstIndex(where: { $0.id == job.id }) { profiles[i] = job }
    }

    func remember(_ pairs: [VerifiedPair]) {
        guard !pairs.isEmpty else { return }
        for p in pairs { known[p.source.ledgerKey] = p.copy.path }
        save(known, "copied")
    }

    func log(_ entry: HistoryEntry) {
        history.insert(entry, at: 0)
        save(history, "history")
    }

    func clearHistory() { history = []; save(history, "history") }

    func notify(title: String, text: String, always: Bool = false) {
        guard Bundle.main.bundleIdentifier != nil, always || !NSApp.isActive else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let content = UNMutableNotificationContent()
            content.title = title; content.body = text
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
