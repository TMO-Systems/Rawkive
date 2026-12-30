import AppKit
import RawkiveCore
import SwiftUI
import UniformTypeIdentifiers

/// Keeps templates and settings in a file the user chose, for example in a cloud drive.
@MainActor @Observable
final class ConfigSync {
    private struct State: Codable, Sendable {
        var file: String
        /// Finds the file again after it was renamed or moved in Finder.
        var bookmark: Data?
        /// Changes when another program replaces the file. Then the bookmark is outdated.
        var number: UInt64?
        /// What the file and this Mac last had in common.
        var base: SharedConfig

        init(file: String, base: SharedConfig) { self.file = file; self.base = base; renew() }
        enum CodingKeys: String, CodingKey { case file, bookmark, number, base }
        private enum OldKeys: String, CodingKey { case folder }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // Version 0.12 stored the folder and always used the same name.
            file = try c.decodeIfPresent(String.self, forKey: .file)
                ?? decoder.container(keyedBy: OldKeys.self).decode(String.self, forKey: .folder) + "/" + SharedConfig.fileName
            bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
            number = try c.decodeIfPresent(UInt64.self, forKey: .number)
            base = try c.decode(SharedConfig.self, forKey: .base)
        }

        private var current: UInt64? { (try? FileManager.default.attributesOfItem(atPath: file))?[.systemFileNumber] as? UInt64 }
        mutating func renew() {
            guard let b = try? URL(fileURLWithPath: file).bookmarkData() else { return }
            bookmark = b; number = current
        }

        /// Follows a file that was moved or replaced. Nil if nothing changed.
        var updated: State? {
            if let moved { return State(file: moved, base: base) }
            guard let now = current, now != number else { return nil }
            var s = self
            s.renew()
            return s
        }

        /// The new path if the file is no longer where it was. A file in the trash does not count.
        var moved: String? {
            var stale = false
            guard !FileManager.default.fileExists(atPath: file), let bookmark,
                  let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                  url.path != file, FileManager.default.fileExists(atPath: url.path), !url.pathComponents.contains(".Trash") else { return nil }
            return url.path
        }
    }
    private struct Missing: Error {}
    enum Status: Equatable { case off, working, done(Date), failed(String), waiting([SharedConfig.Risk]) }

    private(set) var status: Status = .off
    var file: String? { state?.file }

    @ObservationIgnored weak var model: AppModel?
    /// The file contents whose risky changes the user has agreed to.
    @ObservationIgnored private var approved: SharedConfig?
    /// The file contents that the question on screen is about.
    @ObservationIgnored private var shown: SharedConfig?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var waiting: Task<Void, Never>?
    private var state: State?
    @ObservationIgnored private let store: Store

    init(store: Store) {
        self.store = store
        state = store.load(State.self, "sync")
        if state != nil { status = .working }
    }

    /// Looks for changes from other Macs every few seconds. Without a file it does nothing.
    func start() {
        Task { [weak self] in
            while let self {
                await self.sync()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// Several changes in a row, such as typing a name, are written once.
    func changed() {
        guard state != nil else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await self?.sync() }
        }
    }

    func sync() async {
        guard let model, var before = state else { return }
        if running { again = true; return }
        running = true
        let look = before
        if let new = await Task.detached(operation: { look.updated }).value, state?.file == before.file {
            before = new
            remember(before)
        }
        let url = URL(fileURLWithPath: before.file)
        // Cloud drives can be slow, so files are never touched on the main thread.
        let found = await Task.detached { Result { try SharedConfig.read(url) } }.value
        // Another file may have been chosen in the meantime.
        if state?.file == before.file {
            do {
                // A missing file is not written again. It may have a new name on the other Mac.
                guard let theirs = try found.get() else { throw Missing() }
                let mine = model.config
                let joined = SharedConfig.merge(base: state?.base ?? before.base, mine: mine, theirs: theirs) { $0 + L(" (other Mac)", " (anderer Mac)") }
                let risks = SharedConfig.risks(from: mine, to: joined)
                if !risks.isEmpty, approved != theirs {
                    // Nothing is written or taken over until the user has decided.
                    if case .waiting = status {} else { model.notify(title: L("Shared templates", "Gemeinsame Vorlagen"), text: L("A change needs your decision. Open Rawkive.", "Eine Änderung braucht deine Entscheidung. Öffne Rawkive.")) }
                    shown = theirs
                    status = .waiting(risks)
                    running = false
                    return
                }
                if joined != theirs { try await Task.detached { try joined.write(to: url) }.value }
                if state?.file == before.file {
                    // Changes made during the writing stay and go into the next round.
                    if model.config == mine { model.adopt(joined) } else { again = true }
                    if state?.base != joined || joined != theirs, model.config == joined { remember(State(file: before.file, base: joined)) }
                    status = .done(Date())
                }
            } catch { status = .failed(Self.explain(error)) }
        }
        running = false
        if again { again = false; await sync() }
    }

    /// Takes over what the file changes. If it changes again in the meantime, the question comes back.
    func approve() {
        guard let shown else { return }
        approved = shown
        Task { await sync() }
    }

    /// Keeps the templates of this Mac and writes them to the file.
    func reject() {
        guard let file, let shown else { return }
        remember(State(file: file, base: shown))
        Task { await sync() }
    }

    // MARK: Choosing the file

    /// Opens a file that exists. Returns true if it is in use afterwards.
    @discardableResult
    func open(replaceMine: Bool = false) -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = L("Choose a Rawkive configuration", "Wähle eine Rawkive-Config-Datei")
        if let file { panel.directoryURL = URL(fileURLWithPath: file).deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return use(existing: url, replaceMine: replaceMine)
    }

    /// Saves the current templates and settings under a name of the user's choice and uses that file from now on.
    func create() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? SharedConfig.fileName
        if let file { panel.directoryURL = URL(fileURLWithPath: file).deletingLastPathComponent() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attempt { try replace(url) }
    }

    private func use(existing url: URL, replaceMine: Bool) -> Bool {
        attempt {
            guard let model, let theirs = try SharedConfig.read(url) else { throw SharedConfig.FileError.unreadable }
            let mine = model.config
            if theirs != mine {
                switch replaceMine ? .alertFirstButtonReturn : ask(theirs, SharedConfig.risks(from: mine, to: theirs)) {
                case .alertFirstButtonReturn:
                    try store.save(mine, "config-backup-\(Self.stamp())")
                    model.adopt(theirs)
                case .alertSecondButtonReturn:
                    try replace(url)
                    return true
                default: return false
                }
            }
            use(url.path, theirs)
            return true
        } ?? false
    }

    /// A file that is already there is kept under another name.
    private func replace(_ url: URL) throws {
        guard let mine = model?.config else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            let old = url.deletingPathExtension().lastPathComponent + " " + Self.stamp() + ".json"
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(old))
        }
        try mine.write(to: url)
        use(url.path, mine)
    }

    @discardableResult
    private func attempt<T>(_ work: () throws -> T) -> T? {
        do { return try work() } catch {
            let a = NSAlert()
            a.messageText = L("This file cannot be used", "Diese Datei geht nicht")
            a.informativeText = Self.explain(error)
            a.runModal()
            return nil
        }
    }

    /// The file stays where it is.
    func stop() {
        waiting?.cancel()
        state = nil; status = .off
        try? FileManager.default.removeItem(at: store.folder.appendingPathComponent("sync.json"))
    }

    func use(_ path: String, _ base: SharedConfig) { remember(State(file: path, base: base)); status = .done(Date()) }

    private func remember(_ new: State) {
        state = new
        do { try store.save(new, "sync") } catch { status = .failed(error.localizedDescription) }
    }

    private func ask(_ theirs: SharedConfig, _ risks: [SharedConfig.Risk]) -> NSApplication.ModalResponse {
        let a = NSAlert()
        a.messageText = L("Use this configuration?", "Diese Config-Datei verwenden?")
        a.informativeText = L("It contains these templates: ", "Sie enthält diese Vorlagen: ") + theirs.profiles.map(\.name).joined(separator: ", ") + ".\n\n"
            + (risks.isEmpty ? "" : risks.map { "• " + $0.text }.joined(separator: "\n") + "\n\n")
            + L("The version that is replaced is kept as a backup.", "Was ersetzt wird, bleibt als Sicherung erhalten.")
        a.addButton(withTitle: L("Use It Here", "Hier übernehmen"))
        a.addButton(withTitle: L("Replace with Mine", "Durch meine ersetzen"))
        a.addButton(withTitle: L("Cancel", "Abbrechen"))
        return a.runModal()
    }

    private static func stamp() -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"; return f.string(from: Date()) }

    private static func explain(_ error: Error) -> String {
        switch error {
        case is Missing: L("The file is no longer there. Choose it again or save a new one.", "Die Datei ist nicht mehr da. Wähle sie neu aus oder lege eine neue an.")
        case SharedConfig.FileError.folderMissing: L("The folder cannot be reached. Changes stay on this Mac and are added later.", "Der Ordner ist nicht erreichbar. Änderungen bleiben auf diesem Mac und werden später abgeglichen.")
        case SharedConfig.FileError.unreadable: L("The configuration file cannot be read. It is left untouched.", "Die Config-Datei ist nicht lesbar. Sie bleibt unverändert.")
        case SharedConfig.FileError.newerVersion: L("The configuration was saved by a newer Rawkive. Please update Rawkive on this Mac.", "Die Config-Datei stammt von einer neueren Rawkive-Version. Bitte aktualisiere Rawkive auf diesem Mac.")
        default: error.localizedDescription
        }
    }
}

extension SharedConfig.Risk {
    var text: String {
        func short(_ s: String) -> String { s.count > 60 ? s.prefix(57) + "…" : s }
        return switch self {
        case .destination(let t, let path): L("“\(short(t))” copies to \(path)", "„\(short(t))“ kopiert nach \(path)")
        case .backup(let t, let path): L("“\(short(t))” makes a backup in \(path)", "„\(short(t))“ legt ein Backup nach \(path)")
        case .deletesInCloud(let t): L("“\(short(t))” deletes originals even if their copy is only in the cloud", "„\(short(t))“ löscht Originale auch, wenn die Kopie nur in der Cloud liegt")
        case .deletes(let t): L("“\(short(t))” deletes originals after copying", "„\(short(t))“ löscht Originale nach dem Kopieren")
        case .starts(let t): L("“\(short(t))” starts right away", "„\(short(t))“ startet sofort")
        case .unchecked(let t): L("“\(short(t))” no longer checks copies", "„\(short(t))“ prüft Kopien nicht mehr")
        case .noBackup(let t, let path): L("“\(short(t))” no longer makes a backup in \(path)", "„\(short(t))“ macht kein Backup mehr nach \(path)")
        case .deletesProtected(let t): L("“\(short(t))” also deletes originals that were protected in the camera", "„\(short(t))“ löscht auch Originale, die in der Kamera geschützt wurden")
        case .noWarning(let t): L("“\(short(t))” does not warn before deleting protected originals", "„\(short(t))“ warnt nicht, bevor geschützte Originale gelöscht werden")
        case .partial(let t): L("“\(short(t))” no longer imports the whole card", "„\(short(t))“ importiert nicht mehr die ganze Karte")
        case .leavesOut(let t, let types): L("“\(short(t))” no longer imports: \(short(types))", "„\(short(t))“ importiert nicht mehr: \(short(types))")
        case .copiesRightAway: L("New cards are copied right away", "Neue Karten werden sofort kopiert")
        }
    }
}

/// Asks before a shared file changes where recordings go or what is deleted.
struct ConfigQuestion: View {
    let sync: ConfigSync
    let risks: [SharedConfig.Risk]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Notice(text: L("The configuration file wants to change something important:", "Die Config-Datei will etwas Wichtiges ändern:"), icon: "exclamationmark.shield.fill")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(risks.enumerated()), id: \.offset) { Text($0.element.text).fixedSize(horizontal: false, vertical: true) }
            }.font(.lexend(14)).foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                Button(L("Take Over", "Übernehmen")) { sync.approve() }.buttonStyle(MainButton(height: 36))
                Button(L("Keep Mine", "Meine behalten")) { sync.reject() }.buttonStyle(SideButton(height: 36))
            }
            Text(L("“Keep Mine” changes the templates for everyone who uses this file.", "„Meine behalten“ ändert die Vorlagen für alle, die diese Datei benutzen.")).font(.lexend(13)).foregroundStyle(Theme.muted)
        }
    }
}

struct ConfigSection: View {
    let sync: ConfigSync
    var body: some View {
        Section {
            LabeledContent(L("Config file", "Config-Datei")) {
                Text(sync.file.map(shortPath) ?? L("Only on this Mac", "Nur auf diesem Mac")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(sync.file ?? "")
            }
            if let file = sync.file {
                LabeledContent {
                    HStack {
                        Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
                        Button(L("Stop Syncing", "Abgleich beenden")) { sync.stop() }.help(L("The file stays where it is.", "Die Datei bleibt liegen."))
                    }
                } label: {
                    switch sync.status {
                    case .off, .working: Text(L("Comparing…", "Wird abgeglichen …"))
                    case .done(let date): Text(L("Up to date, \(date.formatted(date: .omitted, time: .shortened))", "Abgeglichen um \(date.formatted(date: .omitted, time: .shortened))"))
                    case .waiting: Text(L("Waiting for your decision", "Wartet auf deine Entscheidung")).foregroundStyle(Theme.accent)
                    case .failed(let e): Text(e).foregroundStyle(Theme.accent)
                    }
                }.labeledContentStyle(ButtonRow())
            }
            HStack {
                Button(L("Choose a File…", "Datei wählen …")) { sync.open() }
                Button(L("Save as New File…", "Neue Datei anlegen …")) { sync.create() }
            }
        } header: { Text(L("Backup and sync", "Sicherung und Abgleich")) } footer: {
            Text(L("Saves templates and settings in one file with any name. In a cloud folder, your other Macs can use the same file. History, start at login and updates stay separate on each Mac.", "Speichert Vorlagen und Einstellungen in einer Datei, die heißen darf, wie du willst. In einem Cloud-Ordner nutzen deine anderen Macs dieselbe Datei. Verlauf, Autostart und Updates bleiben auf jedem Mac getrennt.")).foregroundStyle(.secondary)
        }
    }
}
