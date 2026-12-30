import AppKit
import RawkiveCore
import SwiftUI
import UserNotifications

@MainActor @Observable
final class AppModel {
    enum Page: Hashable { case home, card(UUID), profiles, history, settings }

    static let shared = AppModel()

    var sessions: [CardSession] = []
    var page: Page = .home
    /// Chosen before a card is inserted.
    var nextProject = ""
    var nextExisting: String?
    var pickedProfile: UUID?
    private(set) var importingAll = false
    /// The project folder of the last import.
    private(set) var lastProject: (folder: String, date: Date)?
    /// Templates with changes that are not saved yet.
    var drafts: [UUID: Profile] = [:]
    var profiles: [Profile] {
        didSet {
            guard profiles != oldValue else { return }
            save(profiles, "profiles"); sync.changed()
            for new in profiles {
                guard let old = oldValue.first(where: { $0.id == new.id }), old != new else { continue }
                for s in sessions { s.templateChanged(from: old, to: new) }
            }
        }
    }
    var settings: AppSettings { didSet { if settings != oldValue { save(settings, "settings"); sync.changed() } } }
    var mac: MacSettings { didSet { if mac != oldValue { save(mac, "mac") } } }
    private(set) var history: [HistoryEntry]
    /// Every copy ever made, by `MediaFile.ledgerKey`. The newest one is last.
    private(set) var known: [String: [String]]
    var storeError: String?
    /// Checksums of everything that was ever copied and checked. Reading them takes a moment.
    @ObservationIgnored private var book: FingerprintBook?
    @ObservationIgnored private lazy var loading = Task.detached { [store] in FingerprintBook(FingerprintFile(folder: store.folder).load()) }

    @ObservationIgnored let store: Store
    let sync: ConfigSync
    @ObservationIgnored var showWindow: () -> Void = {}
    @ObservationIgnored var showPanel: (CardSession) -> Void = { _ in }

    init(store: Store = .standard) {
        self.store = store
        sync = ConfigSync(store: store)
        // Before 0.13 the folders were a list.
        store.keepCopy("profiles", as: "profiles-before-0.13", ifContains: "\"typeFolders\"")
        settings = store.load(AppSettings.self, "settings") ?? AppSettings()
        mac = store.load(MacSettings.self, "mac") ?? MacSettings()
        history = store.load([HistoryEntry].self, "history") ?? []
        // Older versions cannot read templates for recorders.
        store.keepCopy("profiles", as: "profiles-before-0.17", ifContains: "\"name\"")
        // Before 0.21 there was one second copy instead of backups.
        store.keepCopy("profiles", as: "profiles-before-0.21", ifContains: "\"secondPath\"")
        // Before 0.14 only the newest copy was remembered.
        known = store.load([String: [String]].self, "copies") ?? (store.load([String: String].self, "copied") ?? [:]).mapValues { [$0] }
        let saved = store.load([Profile].self, "profiles") ?? []
        profiles = saved.isEmpty ? Self.starterProfiles() : saved
        if !settings.hasTemplates {
            // Versions before the new design did not have these templates.
            if !saved.isEmpty {
                let base = defaultProfile.basePath
                profiles.insert(contentsOf: Self.designTemplates(base).filter { t in !saved.contains { $0.name == t.name } }, at: 0)
                if settings.defaultProfile == nil { settings.defaultProfile = saved[0].id }
                save(profiles, "profiles")
            }
            settings.hasTemplates = true
            save(settings, "settings")
        }
        sync.model = self
    }

    static func starterProfiles() -> [Profile] {
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Rawkive").path
        func make(_ name: String, _ devices: Set<DeviceKind>, _ levels: [FolderLevel]) -> Profile {
            var p = Profile(name: name, folders: .tree(levels, projectName: "{date}_{project}", folders: starterFolders()))
            p.autoDevices = devices; p.basePath = base
            return p
        }
        return designTemplates(base) + [
            make(L("Drone", "Drohne"), [.drone], [.project, .device, .type]),
            make(L("360° camera", "360°-Kamera"), [.spherical], [.project, .type]),
            make(L("Action cam", "Actioncam"), [.actionCam], [.project, .device, .type]),
        ]
    }

    static func designTemplates(_ base: String) -> [Profile] {
        func make(_ name: String, _ folders: [(String, String, Set<MediaCategory>)]) -> Profile {
            var p = Profile(name: name, folders: .tree([.project, .type], projectName: "{date}_{project}", folders: folders.enumerated().map { TypeFolder(name: String(format: "%02d_", $0 + 1) + L($1.0, $1.1), categories: $1.2) }))
            p.basePath = base
            return p
        }
        var all = make(L("Photo + Video", "Foto + Video"), [("RAW", "RAW", [.raw]), ("JPG", "JPG", [.photo]), ("Video", "Video", [.video]), ("Edit", "Schnitt", []), ("Export", "Export", [])])
        all.autoDevices = [.camera]
        var photos = make(L("Photos only", "Nur Fotos"), [("RAW", "RAW", [.raw]), ("JPG", "JPG", [.photo]), ("Selection", "Auswahl", []), ("Export", "Export", [])])
        photos.categories = [.photo, .raw, .sidecar]
        var film = make(L("Video shoot", "Videodreh"), [("Footage", "Footage", [.video]), ("Audio", "Audio", [.audio]), ("Graphics", "Grafik", []), ("Edit", "Schnitt", []), ("Export", "Export", [])])
        film.autoDevices = [.recorder]
        return [all, photos, film]
    }

    static func starterFolders() -> [TypeFolder] {
        [TypeFolder(name: L("Photos", "Fotos"), categories: [.photo]), TypeFolder(name: "RAW", categories: [.raw]),
         TypeFolder(name: "Videos", categories: [.video]), TypeFolder(name: "360", categories: [.spherical]),
         TypeFolder(name: "Audio", categories: [.audio])]
    }

    var defaultProfile: Profile { profiles.first { $0.id == settings.defaultProfile } ?? profiles[0] }
    /// The card to show: the newest one that is connected.
    var currentCard: CardSession? { sessions.last { $0.volume.isCard && $0.mounted } ?? sessions.last(where: \.volume.isCard) }
    var isBusy: Bool { sessions.contains(where: \.isBusy) }

    // MARK: Volumes

    func start() {
        sync.start()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { AppModel.shared.mounted(url, live: true) }
        }
        center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { AppModel.shared.unmounted(url) }
        }
        lookForCards()
    }

    /// Cards that are connected but not shown yet.
    func lookForCards() {
        for url in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? [] {
            mounted(url, live: false)
        }
    }

    private func mounted(_ url: URL, live: Bool) {
        if live { for s in sessions { s.driveChanged(url) } }
        guard let volume = Volume(url), !sessions.contains(where: { $0.mounted && $0.volume.url.path == url.path }) else { return }
        let before = sessions.last { !$0.mounted && $0.volume.id == volume.id && $0.result?.isComplete == false }
        // A running import stays visible, so that it can be stopped.
        sessions.removeAll { !$0.mounted && !$0.isBusy && $0.volume.id == volume.id }
        forgetOldProject()
        let session = CardSession(volume: volume, model: self)
        if let before { session.resume(before) }
        sessions.append(session)
        if volume.isCard, !isBusy { page = .card(session.id) }
        guard volume.isCard else { return }
        Task {
            await session.scan(first: true)
            if live, volume.blocked { showPanel(session) }
            guard live, session.phase == .ready else { return }
            announce(L("Card inserted: \(volume.name)", "Karte eingesteckt: \(volume.name)"))
            if session.job.startImmediately || settings.insertAction == .copy {
                showPanel(session)
                // Deleting always needs a click.
                await session.settle()
                if !session.job.deleteAfterCopy, session.preview.problem == nil, !session.nothingToDo { await session.start() }
                return
            }
            switch settings.insertAction {
            case .nothing, .copy: break
            case .panel: showPanel(session)
            case .window: showWindow()
            case .notification:
                await session.settle()
                notify(title: volume.name, text: L("New: \(files(session.newFiles)), \(bytes(session.newBytes))", "Neu: \(files(session.newFiles)), \(bytes(session.newBytes))"), always: true)
            }
        }
    }

    private func unmounted(_ url: URL) {
        for s in sessions where s.volume.url.path != url.path { s.driveChanged(url) }
        guard let session = sessions.first(where: { $0.mounted && $0.volume.url.path == url.path }) else { return }
        session.mounted = false
        // Keep the result readable after the card has been ejected.
        if session.result == nil, !session.isBusy { dismiss(session) }
    }

    func dismiss(_ session: CardSession) {
        sessions.removeAll { $0.id == session.id }
        if page == .card(session.id) { page = currentCard.map { .card($0.id) } ?? .home }
    }

    // MARK: Several cards

    /// Cards with something new that can be imported now.
    var waitingCards: [CardSession] {
        sessions.filter { $0.volume.isCard && $0.mounted && $0.phase == .ready && $0.result == nil && !$0.checking && $0.newFiles > 0 && $0.preview.problem == nil }
    }

    /// One after the other, because cards often share a reader and always share the target.
    /// The first project name counts for all cards without one.
    func importAll() async {
        guard !importingAll else { return }
        importingAll = true
        defer { importingAll = false }
        var tried = Set<UUID>()
        while let next = waitingCards.filter({ !tried.contains($0.id) }).min(by: { !$0.needsName && $1.needsName }) {
            tried.insert(next.id)
            await next.start()
            if next.askingForName || next.askingAboutProtected { page = .card(next.id); return }
            if next.result?.cancelled != false { return }
            // The project of this card is now set for the others, and their numbers are counted again.
            for s in sessions { await s.settle() }
        }
    }

    // MARK: Data

    private func save<T: Encodable>(_ value: T, _ name: String) {
        do { try store.save(value, name); storeError = nil } catch { storeError = error.localizedDescription }
    }

    /// What is shared with other Macs.
    var config: SharedConfig { SharedConfig(settings: settings, profiles: profiles) }

    func adopt(_ config: SharedConfig) {
        guard config != self.config else { return }
        let new = config.local()
        var s = new.settings
        s.onboarded = settings.onboarded; s.hasTemplates = settings.hasTemplates
        profiles = new.profiles
        settings = s
    }

    func saveJob(_ job: Profile) {
        if let i = profiles.firstIndex(where: { $0.id == job.id }) { profiles[i] = job }
    }

    /// The next card goes on with the project of this one, because often several cards belong to one job.
    /// The folder counts and not the name, so a date in it stays the same after midnight.
    func startOver(project: String?, text: String = "", template: UUID? = nil) {
        nextProject = ""; nextExisting = project; pickedProfile = project == nil ? nil : template
        lastProject = project.map { ($0, Date()) }
        for s in sessions where s.result == nil && !s.isBusy && (s.project.isEmpty || s.project == text) && s.existingProject == nil {
            s.existingProject = project
            if project != nil, !s.chosen, !s.isChanged, let picked = profiles.first(where: { $0.id == template }) { s.job = picked }
        }
    }

    /// On another day, a new project is more likely.
    func forgetOldProject() {
        guard let last = lastProject, Date().timeIntervalSince(last.date) > 12 * 3600 else { return }
        if nextExisting == last.folder { nextExisting = nil; pickedProfile = nil }
        sessions.removeAll { !$0.mounted && $0.result?.isComplete == true }
        lastProject = nil
    }

    func remember(_ copies: [String: [String]]) {
        guard !copies.isEmpty else { return }
        for (key, paths) in copies { known[key] = (known[key] ?? []).filter { !paths.contains($0) } + paths }
        save(known, "copies")
    }

    func fingerprints() async -> FingerprintBook {
        let old = await loading.value
        if book == nil { book = old }
        return book ?? old
    }

    func remember(_ list: [Fingerprint]) async {
        let new = await fingerprints().unknown(list)
        guard !new.isEmpty else { return }
        book?.add(new)
        do { try FingerprintFile(folder: store.folder).add(new) } catch { storeError = error.localizedDescription }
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
