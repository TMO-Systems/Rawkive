import AppKit
import RawkiveCore
import ServiceManagement
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding(get: { model.page }, set: { if let p = $0 { model.page = p } })) {
                Section(L("Cards", "Karten")) {
                    ForEach(model.sessions.filter(\.volume.isCard)) { row($0) }
                    if !model.sessions.contains(where: \.volume.isCard) {
                        Text(L("Insert a card", "Karte einstecken")).foregroundStyle(.secondary)
                    }
                }
                let others = model.sessions.filter { !$0.volume.isCard }
                if !others.isEmpty { Section(L("Other drives", "Andere Laufwerke")) { ForEach(others) { row($0) } } }
                Section("Rawkive") {
                    Label(L("Profiles", "Profile"), systemImage: "slider.horizontal.3").tag(AppModel.Page.profiles)
                    Label(L("History", "Verlauf"), systemImage: "clock").tag(AppModel.Page.history)
                    Label(L("Settings", "Einstellungen"), systemImage: "gearshape").tag(AppModel.Page.settings)
                }
            }.navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                if let e = model.storeError {
                    Label(L("Settings could not be saved: \(e)", "Einstellungen konnten nicht gespeichert werden: \(e)"), systemImage: "exclamationmark.triangle").padding(8).foregroundStyle(.red)
                }
                switch model.page {
                case .card(let id):
                    if let s = model.sessions.first(where: { $0.id == id }) { CardView(session: s).id(id) }
                case .profiles: ProfilesView()
                case .history: HistoryView()
                case .settings: SettingsView()
                }
            }
        }.frame(minWidth: 780, minHeight: 520)
    }

    private func row(_ s: CardSession) -> some View {
        HStack {
            Label(s.volume.name, systemImage: s.volume.isCard ? "sdcard" : "externaldrive")
            Spacer()
            if s.isBusy || (s.phase == .scanning && s.volume.isCard) { ProgressView().controlSize(.small) }
            else if s.mounted {
                Button { Task { await s.eject() } } label: { Image(systemName: "eject") }.buttonStyle(.borderless).accessibilityLabel(L("Eject \(s.volume.name)", "\(s.volume.name) auswerfen"))
            } else {
                Button { model.dismiss(s) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel(L("Close", "Schließen"))
            }
        }.tag(AppModel.Page.card(s.id))
    }
}

struct CardView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    @State private var tidying = false

    var body: some View {
        Group {
            switch session.phase {
            case .scanning:
                ProgressView(L("Reading card…", "Karte wird gelesen …")).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { if !session.volume.isCard, session.contents == nil { await session.scan(first: true) } }
            case .failed(let e): ContentUnavailableView(L("Card could not be read", "Karte nicht lesbar"), systemImage: "exclamationmark.triangle", description: Text(e))
            case .copying: working(L("Copying and verifying", "Kopieren und prüfen"))
            case .comparing: working(L("Comparing contents", "Inhalte vergleichen"))
            case .deleting: ProgressView(L("Deleting verified originals…", "Geprüfte Originale werden gelöscht …")).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                VStack(spacing: 0) {
                    if session.mounted {
                        Picker("", selection: $tidying) {
                            Text(L("Copy", "Kopieren")).tag(false)
                            Text(L("Compare and tidy up", "Abgleichen und aufräumen")).tag(true)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 12)
                    }
                    if tidying && session.mounted { TidyView(session: session) } else { CopyView(session: session) }
                }
            }
        }.navigationTitle(session.volume.name)
    }

    private func working(_ title: String) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.title2)
            ProgressView(value: session.progress.fraction).frame(maxWidth: 420)
            Text(L("\(session.progress.doneFiles) of \(session.progress.totalFiles) files", "\(session.progress.doneFiles) von \(session.progress.totalFiles) Dateien")).monospacedDigit()
            Text(session.progress.current).foregroundStyle(.secondary).lineLimit(1)
            Button(L("Stop", "Abbrechen")) { session.stop() }
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Notice: View {
    let text: String
    let icon: String
    var color: Color = .secondary
    var body: some View { Label { Text(text).textSelection(.enabled) } icon: { Image(systemName: icon).foregroundStyle(color) } }
}

struct NothingNew: View {
    var body: some View {
        Notice(text: L("Nothing new. Everything was copied earlier. To copy it again, turn off “Skip files copied earlier”.", "Nichts Neues. Alles wurde schon früher kopiert. Zum erneuten Kopieren schalte „Früher kopierte Dateien überspringen“ aus."), icon: "checkmark.circle.fill", color: .green)
    }
}

struct CopyView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    @State private var showOptions = false

    var body: some View {
        let preview = session.preview
        VStack(spacing: 0) {
            Form {
                results
                if let c = session.contents, session.mounted {
                    if session.nothingToDo { Section { NothingNew() } }
                    overview(c)
                    destination(preview)
                    Section {
                        DisclosureGroup(L("Settings for this run", "Einstellungen für diesen Vorgang"), isExpanded: $showOptions) { EmptyView() }
                        if session.isChanged {
                            HStack {
                                Text(L("Changed for this run only.", "Nur für diesen Vorgang geändert.")).foregroundStyle(.secondary)
                                Spacer()
                                Button(L("Reset", "Zurücksetzen")) { if let p = model.profiles.first(where: { $0.id == session.job.id }) { session.use(p) } }
                                Button(L("Save to Profile", "Im Profil speichern")) { model.saveJob(session.job) }
                            }
                        }
                    }
                    if showOptions { ProfileEditor(profile: $session.job, card: session.volume) }
                }
            }.formStyle(.grouped)
            if session.mounted {
                Divider()
                HStack {
                    Toggle(L("Delete originals afterwards", "Originale danach löschen"), isOn: $session.job.deleteAfterCopy).disabled(session.volume.readOnly)
                    if session.volume.readOnly { Text(L("Card is locked", "Karte ist schreibgeschützt")).foregroundStyle(.secondary) }
                    Spacer()
                    Button(session.job.deleteAfterCopy && !session.volume.readOnly ? L("Copy and Delete Originals", "Kopieren und Originale löschen") : L("Copy", "Kopieren")) { Task { await session.copy() } }
                        .buttonStyle(.borderedProminent).tint(session.job.deleteAfterCopy && !session.volume.readOnly ? .red : nil)
                        .keyboardShortcut(.defaultAction).controlSize(.large)
                        .disabled(preview.problem != nil || preview.paths.isEmpty || session.nothingToDo)
                }.padding(12)
            }
        }
    }

    @ViewBuilder private var results: some View {
        if let m = session.message { Section { Notice(text: m, icon: "exclamationmark.triangle.fill", color: .orange) } }
        if let r = session.result {
            Section(L("Result", "Ergebnis")) {
                if r.isComplete {
                    Notice(text: L("\(r.copied) files copied and verified, \(r.alreadyThere) were already there.", "\(r.copied) Dateien kopiert und geprüft, \(r.alreadyThere) waren schon da."), icon: "checkmark.circle.fill", color: .green)
                } else if r.cancelled {
                    Notice(text: L("Stopped. \(r.copied) files are copied and verified.", "Abgebrochen. \(r.copied) Dateien sind kopiert und geprüft."), icon: "stop.circle.fill", color: .orange)
                }
                if session.everythingVerified {
                    Notice(text: L("Every photo, video and audio file on this card has a verified copy. You can format it in the camera.", "Alle Fotos, Videos und Tonaufnahmen dieser Karte sind geprüft gesichert. Du kannst sie in der Kamera formatieren."), icon: "checkmark.shield.fill", color: .green)
                }
                if !r.failures.isEmpty { failures(r.failures, L("\(r.failures.count) files could not be copied. Nothing was deleted.", "\(r.failures.count) Dateien konnten nicht kopiert werden. Es wurde nichts gelöscht.")) }
                if let folder = r.folders.sorted().first { Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) } }
            }
        }
        if let d = session.deletion {
            Section(L("Card", "Karte")) {
                Notice(text: L("\(d.deleted) originals deleted, \(bytes(d.deletedBytes)) freed.", "\(d.deleted) Originale gelöscht, \(bytes(d.deletedBytes)) frei geworden."), icon: "trash", color: .green)
                if !d.kept.isEmpty { failures(d.kept, L("\(d.kept.count) files were kept to be safe.", "\(d.kept.count) Dateien wurden zur Sicherheit behalten.")) }
            }
        }
        if !session.mounted { Section { Notice(text: L("The card has been ejected.", "Die Karte ist ausgeworfen."), icon: "eject.fill") } }
    }

    private func failures(_ list: [FileFailure], _ title: String) -> some View {
        DisclosureGroup {
            ForEach(list.prefix(200), id: \.self) { f in LabeledContent(f.path, value: localizedReason(f.reason)) }
        } label: { Notice(text: title, icon: "exclamationmark.triangle.fill", color: .orange) }
    }

    private func overview(_ c: CardContents) -> some View {
        Section(L("On this card", "Auf dieser Karte")) {
            LabeledContent(L("Detected", "Erkannt"), value: [c.device.title, c.model].compactMap { $0 }.joined(separator: " · "))
            LabeledContent(L("New", "Neu"), value: L("\(session.newFiles) of \(c.files.count) files, \(bytes(session.newBytes))", "\(session.newFiles) von \(c.files.count) Dateien, \(bytes(session.newBytes))"))
            LabeledContent(L("Contents", "Inhalt")) {
                HStack(spacing: 14) {
                    ForEach(MediaCategory.allCases.filter { c.count($0) > 0 }) { k in Label("\(c.count(k))", systemImage: k.icon).help(k.title).accessibilityLabel("\(c.count(k)) \(k.title)") }
                }
            }
            if !c.unknownFiles.isEmpty {
                DisclosureGroup(L("Unknown files, they stay on the card: \(c.unknownFiles.count)", "Unbekannte Dateien, sie bleiben auf der Karte: \(c.unknownFiles.count)")) {
                    ForEach(c.unknownFiles.prefix(200), id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
            }
            if !c.unreadable.isEmpty { Notice(text: L("\(c.unreadable.count) folders could not be read.", "\(c.unreadable.count) Ordner waren nicht lesbar."), icon: "exclamationmark.triangle.fill", color: .orange) }
        }
    }

    private func destination(_ preview: (paths: [String], problem: String?)) -> some View {
        Section(L("Destination", "Ziel")) {
            Picker(L("Profile", "Profil"), selection: Binding(get: { session.job.id }, set: { id in if let p = model.profiles.first(where: { $0.id == id }) { session.use(p) } })) {
                ForEach(model.profiles) { Text($0.name).tag($0.id) }
            }
            FolderField(title: L("Folder", "Zielordner"), path: $session.job.basePath)
            ProjectField(session: session)
            if let p = preview.problem { Notice(text: p, icon: "exclamationmark.triangle.fill", color: .orange) }
            else {
                LabeledContent(L("Example", "Beispiel")) {
                    VStack(alignment: .trailing) { ForEach(preview.paths, id: \.self) { Text($0).font(.caption).lineLimit(1).truncationMode(.middle).help($0) } }
                }
            }
        }
    }
}

/// Choose an existing project or name a new one.
struct ProjectField: View {
    @Bindable var session: CardSession
    @State private var newProject = false
    var body: some View {
        if session.job.levels.contains(.project) {
            let projects = session.projects
            if !newProject, !projects.isEmpty {
                Picker(L("Project", "Projekt"), selection: Binding(get: { projects.contains(session.project) ? session.project : "" }, set: { session.project = $0 })) {
                    Text(L("None", "Keins")).tag("")
                    ForEach(projects, id: \.self) { Text($0).tag($0) }
                }
                Button(L("New Project…", "Neues Projekt …")) { session.project = ""; newProject = true }
            } else {
                TextField(L("New project", "Neues Projekt"), text: $session.project, prompt: Text(L("e.g. Wedding Meyer", "z. B. Hochzeit Meyer")))
                if !projects.isEmpty { Button(L("Choose Existing Project", "Vorhandenes Projekt wählen")) { session.project = ""; newProject = false } }
            }
        }
    }
}

struct TidyView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    @State private var filter: CompareStatus = .missing
    @State private var confirming = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Form {
                if let m = session.message { Section { Notice(text: m, icon: "exclamationmark.triangle.fill", color: .orange) } }
                if let d = session.deletion {
                    Section { Notice(text: L("\(d.deleted) originals deleted, \(bytes(d.deletedBytes)) freed. \(d.kept.count) kept.", "\(d.deleted) Originale gelöscht, \(bytes(d.deletedBytes)) frei geworden. \(d.kept.count) behalten."), icon: "trash", color: .green) }
                }
                Section {
                    ForEach(model.settings.compareFolders, id: \.self) { f in
                        HStack {
                            Label(shortPath(f), systemImage: "folder").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { model.settings.compareFolders.removeAll { $0 == f }; session.comparison = nil } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(L("Remove", "Entfernen"))
                        }
                    }
                    HStack {
                        Button(L("Add Folder…", "Ordner hinzufügen …")) { if let p = chooseFolder() { add(p) } }
                        if !session.job.basePath.isEmpty, !model.settings.compareFolders.contains(session.job.basePath) {
                            Button(L("Add \(shortPath(session.job.basePath))", "\(shortPath(session.job.basePath)) hinzufügen")) { add(session.job.basePath) }
                        }
                    }
                } header: { Text(L("Is it already in these folders?", "Liegt es schon in diesen Ordnern?")) } footer: {
                    Text(L("Rawkive compares the full contents, so renamed files are found too.", "Rawkive vergleicht den vollen Inhalt und findet auch umbenannte Dateien.")).foregroundStyle(.secondary)
                }
                if let c = session.comparison { list(c) }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Button(L("Compare", "Abgleichen")) { Task { await session.compare(with: model.settings.compareFolders); if session.comparison?.groups.contains(where: { $0.status == .missing }) == false { filter = .present } } }
                    .disabled(model.settings.compareFolders.isEmpty)
                Spacer()
                if let pairs = session.comparison?.removable, !pairs.isEmpty {
                    Button(L("Delete \(pairs.count) Saved Files…", "\(pairs.count) gesicherte Dateien löschen …"), role: .destructive) { confirming = true }
                        .disabled(session.volume.readOnly)
                        .confirmationDialog(L("Delete \(pairs.count) files from “\(session.volume.name)”?", "\(pairs.count) Dateien von „\(session.volume.name)“ löschen?"), isPresented: $confirming) {
                            Button(L("Delete for Good", "Endgültig löschen"), role: .destructive) { Task { await session.deleteCompared() } }
                        } message: {
                            Text(L("\(bytes(pairs.reduce(0) { $0 + $1.source.size })). Identical copies are in: \(places(pairs)). This cannot be undone.", "\(bytes(pairs.reduce(0) { $0 + $1.source.size })). Identische Kopien liegen in: \(places(pairs)). Das lässt sich nicht rückgängig machen."))
                        }
                }
            }.padding(12)
        }
    }

    private func add(_ p: String) {
        if !model.settings.compareFolders.contains(p) { model.settings.compareFolders.append(p) }
        session.comparison = nil
    }

    private func places(_ pairs: [VerifiedPair]) -> String {
        let folders = Set(pairs.map { shortPath($0.copy.deletingLastPathComponent().path) }).sorted()
        return folders.prefix(4).joined(separator: ", ") + (folders.count > 4 ? L(" and \(folders.count - 4) more", " und \(folders.count - 4) weiteren") : "")
    }

    private func list(_ c: CompareResult) -> some View {
        Section {
            Picker("", selection: $filter) {
                Text(L("Missing", "Fehlt") + " (\(c.groups.filter { $0.status == .missing }.count))").tag(CompareStatus.missing)
                Text(L("Incomplete", "Unvollständig") + " (\(c.groups.filter { $0.status == .partial }.count))").tag(CompareStatus.partial)
                Text(L("Saved", "Gesichert") + " (\(c.groups.filter { $0.status == .present }.count))").tag(CompareStatus.present)
            }.pickerStyle(.segmented).labelsHidden()
            let shown = c.groups.filter { $0.status == filter }
            ForEach(shown.prefix(500)) { g in
                LabeledContent {
                    Text(g.found.first.map { shortPath($0.copy.path) } ?? bytes(g.group.files.reduce(0) { $0 + $1.size })).lineLimit(1).truncationMode(.middle)
                } label: {
                    Label(g.group.lead?.relativePath ?? g.id, systemImage: g.group.lead?.category.icon ?? "doc")
                    if g.group.files.count > 1 { Text(L("\(g.group.files.count) files that belong together", "\(g.group.files.count) zusammengehörige Dateien")) }
                }
            }
            if shown.count > 500 { Text(L("and \(shown.count - 500) more", "und \(shown.count - 500) weitere")).foregroundStyle(.secondary) }
            if c.skippedCloudFiles > 0 { Notice(text: L("\(c.skippedCloudFiles) cloud files are not on this Mac and were not compared.", "\(c.skippedCloudFiles) Cloud-Dateien liegen nicht auf diesem Mac und wurden nicht verglichen."), icon: "icloud") }
            if !c.unreadable.isEmpty { Notice(text: L("\(c.unreadable.count) folders could not be read.", "\(c.unreadable.count) Ordner waren nicht lesbar."), icon: "exclamationmark.triangle.fill", color: .orange) }
        } header: { Text(L("Recordings", "Aufnahmen")) }
    }
}

struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: UUID?
    var body: some View {
        @Bindable var model = model
        let id = selected ?? model.defaultProfile.id
        Form {
            Section {
                Picker(L("Profile", "Profil"), selection: Binding(get: { id }, set: { selected = $0 })) { ForEach(model.profiles) { Text($0.name).tag($0.id) } }
                HStack {
                    Button(L("New", "Neu")) { var p = Profile(name: L("New profile", "Neues Profil"), typeFolders: AppModel.starterFolders()); p.basePath = model.defaultProfile.basePath; insert(p) }
                    Button(L("Duplicate", "Duplizieren")) {
                        if var p = model.profiles.first(where: { $0.id == id }) { p.id = UUID(); p.name += L(" copy", " Kopie"); p.autoDevices = []; insert(p) }
                    }
                    Button(L("Delete", "Löschen"), role: .destructive) { model.profiles.removeAll { $0.id == id }; selected = nil }.disabled(model.profiles.count < 2)
                }
            }
            if let i = model.profiles.firstIndex(where: { $0.id == id }) {
                // Look the profile up again on every access, because the list may have changed.
                let profile = Binding(get: { model.profiles.first { $0.id == id } ?? model.profiles[min(i, model.profiles.count - 1)] }, set: { new in if let n = model.profiles.firstIndex(where: { $0.id == id }) { model.profiles[n] = new } })
                Section(L("General", "Allgemein")) {
                    TextField(L("Name", "Name"), text: profile.name)
                    Toggle(L("Use when no other profile fits", "Verwenden, wenn kein anderes passt"), isOn: Binding(get: { model.defaultProfile.id == id }, set: { if $0 { model.settings.defaultProfile = id } }))
                    ForEach(DeviceKind.allCases.filter { $0 != .unknown }) { d in
                        Toggle(L("Load automatically: \(d.title)", "Automatisch laden: \(d.title)"), isOn: Binding(get: { profile.wrappedValue.autoDevices.contains(d) }, set: { on in
                            // One device can load only one profile.
                            for n in model.profiles.indices { model.profiles[n].autoDevices.remove(d) }
                            if on, let n = model.profiles.firstIndex(where: { $0.id == id }) { model.profiles[n].autoDevices.insert(d) }
                        }))
                    }
                }
                ProfileEditor(profile: profile).id(id)
            }
        }.formStyle(.grouped).navigationTitle(L("Profiles", "Profile"))
    }
    private func insert(_ p: Profile) { model.profiles.append(p); selected = p.id }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.history.isEmpty { ContentUnavailableView(L("No runs yet", "Noch keine Vorgänge"), systemImage: "clock") }
            else {
                List(model.history) { e in
                    DisclosureGroup {
                        ForEach(e.folders, id: \.self) { f in Button(shortPath(f)) { NSWorkspace.shared.open(URL(fileURLWithPath: f)) }.buttonStyle(.link) }
                        ForEach(e.failures.prefix(100), id: \.self) { f in LabeledContent(f.path, value: localizedReason(f.reason)) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text([e.card, e.project].filter { !$0.isEmpty }.joined(separator: " → ")).font(.headline)
                            Text(summary(e)).foregroundStyle(e.failures.isEmpty && !e.cancelled ? Color.secondary : .orange)
                        }
                    }
                }
            }
        }
        .navigationTitle(L("History", "Verlauf"))
        .toolbar { Button(L("Clear", "Leeren")) { model.clearHistory() }.disabled(model.history.isEmpty) }
    }
    private func summary(_ e: HistoryEntry) -> String {
        var parts = [e.date.formatted(date: .abbreviated, time: .shortened)]
        if e.kind == .copy { parts.append(L("\(e.copied) copied, \(e.alreadyThere) already there", "\(e.copied) kopiert, \(e.alreadyThere) schon da")) }
        if e.deleted > 0 { parts.append(L("\(e.deleted) deleted from card", "\(e.deleted) von der Karte gelöscht")) }
        parts.append(bytes(e.bytes))
        if e.cancelled { parts.append(L("stopped", "abgebrochen")) }
        if !e.failures.isEmpty { parts.append(L("\(e.failures.count) problems", "\(e.failures.count) Probleme")) }
        return parts.joined(separator: " · ")
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var login = LoginItem.isOn
    @State private var loginError: String?
    @State private var autoCheck = Updates.shared.automatic
    @State private var autoInstall = Updates.shared.installs
    @State private var newExtension = ""
    @State private var newCategory: MediaCategory = .video

    var body: some View {
        @Bindable var model = model
        Form {
            Section(L("When a card is inserted", "Wenn eine Karte eingesteckt wird")) {
                Picker(L("Action", "Aktion"), selection: $model.settings.insertAction) {
                    Text(L("Small window below the menu bar icon", "Kleines Fenster unter dem Symbol")).tag(AppSettings.InsertAction.panel)
                    Text(L("Open the main window", "Hauptfenster öffnen")).tag(AppSettings.InsertAction.window)
                    Text(L("Show notification", "Mitteilung zeigen")).tag(AppSettings.InsertAction.notification)
                    Text(L("Copy right away", "Sofort kopieren")).tag(AppSettings.InsertAction.copy)
                    Text(L("Do nothing", "Nichts tun")).tag(AppSettings.InsertAction.nothing)
                }
                if model.settings.insertAction == .copy { Text(L("If the profile deletes originals, Rawkive still waits for your click.", "Wenn das Profil Originale löscht, wartet Rawkive trotzdem auf deinen Klick.")).font(.caption).foregroundStyle(.secondary) }
                Toggle(L("Detect the device and load its profile", "Gerät erkennen und passendes Profil laden"), isOn: $model.settings.detectProfile)
                Picker(L("Default profile", "Standardprofil"), selection: Binding(get: { model.defaultProfile.id }, set: { model.settings.defaultProfile = $0 })) { ForEach(model.profiles) { Text($0.name).tag($0.id) } }
                Toggle(isOn: Binding(get: { login }, set: { loginError = LoginItem.set($0); login = LoginItem.isOn })) {
                    Text(L("Start at login", "Beim Anmelden starten"))
                    Text(L("Runs in the background and waits for cards. Only the menu bar icon is visible.", "Läuft im Hintergrund und wartet auf Karten. Sichtbar ist nur das Symbol in der Menüleiste."))
                }
                if let loginError {
                    Text(loginError).foregroundStyle(.red)
                    Button(L("Open Login Items Settings", "Einstellungen für Anmeldeobjekte öffnen")) { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Section(L("Setup", "Einrichtung")) {
                Button(L("Open Setup Guide Again", "Einrichtung erneut öffnen")) { model.settings.onboarded = false }
            }
            Section(L("More file types", "Weitere Dateitypen")) {
                ForEach(model.settings.customExtensions.sorted { $0.key < $1.key }, id: \.key) { ext, category in
                    LabeledContent("." + ext) {
                        Text(category.title)
                        Button { model.settings.customExtensions[ext] = nil } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(L("Remove", "Entfernen"))
                    }
                }
                HStack {
                    TextField(L("Extension", "Endung"), text: $newExtension, prompt: Text("xyz"))
                    Picker("", selection: $newCategory) { ForEach(MediaCategory.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                    Button(L("Add", "Hinzufügen")) { for e in parseExtensions(newExtension) { model.settings.customExtensions[e] = newCategory }; newExtension = "" }.disabled(parseExtensions(newExtension).isEmpty)
                }
            }
            Section("Updates") {
                if Updates.shared.isAvailable {
                    Toggle(L("Check for updates automatically", "Automatisch nach Updates suchen"), isOn: $autoCheck).onChange(of: autoCheck) { _, v in Updates.shared.automatic = v }
                    Toggle(L("Install updates automatically", "Updates automatisch installieren"), isOn: $autoInstall).onChange(of: autoInstall) { _, v in Updates.shared.installs = v }.disabled(!autoCheck)
                    Button(L("Check Now", "Jetzt suchen")) { Updates.shared.check() }
                } else { Text(L("This build does not update itself.", "Diese Version aktualisiert sich nicht selbst.")).foregroundStyle(.secondary) }
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
            }
        }.formStyle(.grouped).navigationTitle(L("Settings", "Einstellungen"))
    }
}
