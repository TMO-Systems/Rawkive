import AppKit
import RawkiveCore
import ServiceManagement
import SwiftUI

struct Notice: View {
    let text: String
    let icon: String
    var color = Theme.accent
    var body: some View {
        Label { Text(text).font(.lexend(14)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) } icon: { Image(systemName: icon).foregroundStyle(color) }
    }
}

/// Second line of a switch.
struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.lexend(13)).foregroundStyle(Theme.muted) }
}

struct TidyView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    let back: () -> Void
    @State private var filter: CompareStatus = .missing
    @State private var confirming = false

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PageTitle(L("Compare and free up", "Abgleichen und Karte leeren"))
                Spacer()
                Button(L("Back", "Zurück"), action: back).buttonStyle(SideButton())
            }.padding(.horizontal, 48).padding(.top, 40).padding(.bottom, 12)
            Form {
                if let m = session.message { Section { Notice(text: m, icon: "exclamationmark.triangle.fill") } }
                if let d = session.deletion {
                    Section { Notice(text: L("Originals deleted: \(d.deleted), kept: \(d.kept.count). \(bytes(d.deletedBytes)) freed.", "Originale gelöscht: \(d.deleted), behalten: \(d.kept.count). \(bytes(d.deletedBytes)) frei geworden."), icon: "trash") }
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
                        ForEach(Set(session.usedPlaces.map { $0.path.isEmpty ? session.job.basePath : $0.path }).filter { !$0.isEmpty && !model.settings.compareFolders.contains($0) }.sorted(), id: \.self) { f in
                            Button { add(f) } label: { Text(L("Add \(shortPath(f))", "\(shortPath(f)) hinzufügen")).lineLimit(1).truncationMode(.middle).frame(maxWidth: 380) }.help(f)
                        }
                    }
                } header: { Text(L("Is it already in these folders?", "Liegt es schon in diesen Ordnern?")) } footer: {
                    Text(L("Rawkive compares the full contents, so renamed files are found too.", "Rawkive vergleicht den vollen Inhalt und findet auch umbenannte Dateien.")).foregroundStyle(.secondary)
                }
                if let c = session.comparison {
                    if session.comparedFolders != model.settings.compareFolders { Section { Text(L("Compared with ", "Verglichen mit ") + session.comparedFolders.map(shortPath).joined(separator: ", ")) } }
                    list(c)
                }
            }.onAppear { if let c = session.comparison { filter = first(c) } }.settingsForm().frame(maxWidth: 760).padding(.horizontal, 28)
            Line().padding(.horizontal, 48)
            HStack {
                Button(L("Compare", "Abgleichen")) { Task { await session.compare(with: model.settings.compareFolders); if let c = session.comparison { filter = first(c) } } }
                    .buttonStyle(MainButton()).disabled(model.settings.compareFolders.isEmpty)
                Spacer()
                if let pairs = session.comparison?.removable(cloud: session.job.deleteInCloud, protected: session.job.deleteProtected), !pairs.isEmpty {
                    Button(pairs.contains(where: \.isUnread) ? L("Delete Files (\(pairs.count))…", "Dateien löschen (\(pairs.count)) …") : L("Delete Saved Files (\(pairs.count))…", "Gesicherte Dateien löschen (\(pairs.count)) …"), role: .destructive) { confirming = true }
                        .buttonStyle(SideButton()).disabled(session.volume.readOnly)
                        .confirmationDialog(L("Delete \(files(pairs.count)) from “\(session.volume.name)”?", "\(files(pairs.count)) von „\(session.volume.name)“ löschen?"), isPresented: $confirming) {
                            Button(L("Delete for Good", "Endgültig löschen"), role: .destructive) { Task { await session.deleteCompared(cloud: session.job.deleteInCloud, protected: session.job.deleteProtected) } }
                        } message: {
                            let locked = session.job.deleteProtected ? session.comparison?.protected ?? 0 : 0
                            Text((locked > 0 ? protectedGoes(locked) + " " : "") + (pairs.contains { $0.backupCopies.count < session.job.backups.count } ? L("The template wants backups, but only one copy was looked for. ", "Die Vorlage will Backups, gesucht wurde aber nur eine Kopie. ") : "") + unread(pairs) + L("\(bytes(pairs.reduce(0) { $0 + $1.source.size })). Copies are in: \(places(pairs)). This cannot be undone.", "\(bytes(pairs.reduce(0) { $0 + $1.source.size })). Kopien liegen in: \(places(pairs)). Das lässt sich nicht rückgängig machen."))
                        }
                }
            }.padding(.horizontal, 48).padding(.vertical, 24)
        }
    }

    /// Opens the list that matters most.
    private func first(_ c: CompareResult) -> CompareStatus { [.missing, .partial, .remembered].first { s in c.groups.contains { $0.status == s } } ?? .present }

    private func add(_ p: String) {
        if !model.settings.compareFolders.contains(p) { model.settings.compareFolders.append(p) }
        session.comparison = nil
    }

    private func unread(_ pairs: [VerifiedPair]) -> String {
        let n = pairs.filter(\.isUnread).count
        return n == 0 ? "" : L("\(files(n)) of them \(n == 1 ? "has a copy" : "have copies") only in the cloud, which Rawkive did not check. ", "Bei \(n == 1 ? "1 Datei" : "\(n) Dateien") davon liegt die Kopie nur in der Cloud, Rawkive hat sie nicht geprüft. ")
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
                let old = c.groups.filter { $0.status == .remembered }.count
                if old > 0 { Text(L("Copied before", "Früher kopiert") + " (\(old))").tag(CompareStatus.remembered) }
            }.pickerStyle(.segmented).labelsHidden()
            let unread = c.groups.flatMap(\.withCloud).filter(\.isUnread).count, stay = c.cloudOnly - (session.job.deleteInCloud ? unread : 0)
            if c.protected > 0 {
                @Bindable var session = session
                if !session.job.deleteProtected { Notice(text: protectedStays(c.protected), icon: "lock.fill") }
                Toggle(isOn: $session.job.deleteProtected) { Text(protectedChoice); Text(protectedRule) }.disabled(session.volume.readOnly)
            }
            if stay > 0 { Notice(text: cloudKeeps(stay, allowed: session.job.deleteInCloud), icon: "icloud") }
            if unread > 0 {
                @Bindable var session = session
                Toggle(isOn: $session.job.deleteInCloud) { Text(L("Delete originals \(cloudChoice.lowercasedFirst)", "Originale löschen, \(cloudChoice.lowercasedFirst)")); Text(cloudRule) }.disabled(session.volume.readOnly)
            }
            let shown = c.groups.filter { $0.status == filter }
            if filter == .remembered { Notice(text: L("Exactly these recordings were copied and checked before. Their copies are not in these folders or only in the cloud, so Rawkive cannot tell whether they are still fine.", "Genau diese Aufnahmen wurden schon einmal geprüft kopiert. Ihre Kopien liegen nicht in diesen Ordnern oder nur in der Cloud. Ob sie heute noch heil sind, kann Rawkive nicht sagen."), icon: "clock.arrow.circlepath") }
            ForEach(shown.prefix(500)) { g in
                LabeledContent {
                    Text(g.found.first.map { shortPath($0.copy.path) } ?? bytes(g.group.files.reduce(0) { $0 + $1.size })).lineLimit(1).truncationMode(.middle)
                } label: {
                    Label(g.group.lead?.relativePath ?? g.id, systemImage: g.group.lead?.category.icon ?? "doc")
                    if g.group.files.count > 1 { Text(L("\(g.group.files.count) files that belong together", "\(g.group.files.count) zusammengehörige Dateien")) }
                }
            }
            if shown.count > 500 { Text(L("and \(shown.count - 500) more", "und \(shown.count - 500) weitere")).foregroundStyle(.secondary) }
            if c.cloudOnly == 0, c.skippedCloudFiles > 0 { Notice(text: L("\(c.skippedCloudFiles) cloud files are not on this Mac and were not compared.", "\(c.skippedCloudFiles) Cloud-Dateien liegen nicht auf diesem Mac und wurden nicht verglichen."), icon: "icloud") }
            if !c.unreadable.isEmpty { Notice(text: L("Could not be read: \(folders(c.unreadable.count)).", "Nicht lesbar: \(folders(c.unreadable.count))."), icon: "exclamationmark.triangle.fill") }
        } header: { Text(L("Recordings", "Aufnahmen")) }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var login = LoginItem.isOn
    @State private var loginError: String?
    @State private var explaining = false
    @State private var autoCheck = Updates.shared.automatic
    @State private var autoInstall = Updates.shared.installs
    @State private var newExtension = ""
    @State private var newCategory: MediaCategory = .video

    /// Without any icon, people have to know how to get back.
    private func explain() { explaining = !model.mac.menuBarIcon && !model.mac.dockIcon }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
        PageTitle(L("Settings", "Einstellungen")).padding(.horizontal, 48).padding(.top, 40)
            .alert(L("Rawkive is now invisible in the background", "Rawkive ist im Hintergrund jetzt unsichtbar"), isPresented: $explaining) { Button("OK") {} } message: {
                Text(L("Rawkive keeps waiting for cards in the background. To open it, start Rawkive again from Spotlight or the Applications folder.", "Rawkive wartet weiter im Hintergrund auf Karten. Zum Öffnen startest du Rawkive einfach noch einmal über Spotlight oder den Programme-Ordner."))
            }
        Form {
            Section(L("When a card is inserted", "Wenn eine Karte eingesteckt wird")) {
                Picker(L("Action", "Aktion"), selection: $model.settings.insertAction) {
                    Text(L("Small window at the top of the screen", "Kleines Fenster oben am Bildschirm")).tag(AppSettings.InsertAction.panel)
                    Text(L("Open the main window", "Hauptfenster öffnen")).tag(AppSettings.InsertAction.window)
                    Text(L("Show notification", "Mitteilung zeigen")).tag(AppSettings.InsertAction.notification)
                    Text(L("Copy right away", "Sofort kopieren")).tag(AppSettings.InsertAction.copy)
                    Text(L("Do nothing", "Nichts tun")).tag(AppSettings.InsertAction.nothing)
                }
                if model.settings.insertAction == .copy { Text(L("If the template deletes originals, Rawkive still waits for your click.", "Wenn die Vorlage Originale löscht, wartet Rawkive trotzdem auf deinen Klick.")).font(.caption).foregroundStyle(.secondary) }
                Toggle(L("Detect the device and load its template", "Gerät erkennen und passende Vorlage laden"), isOn: $model.settings.detectProfile)
                Picker(L("Default template", "Standardvorlage"), selection: Binding(get: { model.defaultProfile.id }, set: { model.settings.defaultProfile = $0 })) { ForEach(model.profiles) { Text($0.name).tag($0.id) } }
                Toggle(isOn: Binding(get: { login }, set: { loginError = LoginItem.set($0); login = LoginItem.isOn })) {
                    Text(L("Start at login", "Beim Anmelden starten"))
                    Hint(L("Runs in the background and waits for cards. No window opens.", "Läuft im Hintergrund und wartet auf Karten. Es öffnet sich kein Fenster."))
                }
                if let loginError {
                    Text(loginError).foregroundStyle(Theme.accent)
                    Button(L("Open Login Items Settings", "Einstellungen für Anmeldeobjekte öffnen")) { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Section(L("In the background", "Im Hintergrund")) {
                Text(L("If you close the window, Rawkive keeps running and waits for cards. You choose where you still see it.", "Schließt du das Fenster, läuft Rawkive weiter und wartet auf Karten. Wo du es dann noch siehst, bestimmst du.")).foregroundStyle(.secondary)
                Toggle(isOn: Binding(get: { model.mac.menuBarIcon }, set: { model.mac.menuBarIcon = $0; explain() })) {
                    Text(L("Show icon in the menu bar", "Symbol in der Menüleiste zeigen"))
                    if !model.mac.menuBarIcon { Hint(L("The icon appears only during an import.", "Das Symbol erscheint nur während eines Imports.")) }
                }
                Toggle(isOn: Binding(get: { model.mac.dockIcon }, set: { model.mac.dockIcon = $0; explain() })) {
                    Text(L("Show icon in the Dock", "Symbol im Dock zeigen"))
                    if !model.mac.dockIcon { Hint(L("Rawkive is in the Dock only while its window is open.", "Rawkive ist nur im Dock, solange das Fenster offen ist.")) }
                }
                Toggle(isOn: $model.mac.startHidden) {
                    Text(L("Start hidden", "Versteckt starten"))
                    Hint(L("Opening Rawkive starts it in the background, without a window. Open it once more to see the window.", "Beim Öffnen startet Rawkive im Hintergrund, ohne Fenster. Öffnest du es noch einmal, kommt das Fenster."))
                }
                LabeledContent {
                    Button(L("Quit Rawkive", "Rawkive beenden")) { NSApp.terminate(nil) }
                } label: {
                    Text(L("Quit completely", "Ganz beenden"))
                    Hint(L("Cards are no longer detected then.", "Karten werden dann nicht mehr erkannt."))
                }.labeledContentStyle(ButtonRow())
            }
            ConfigSection(sync: model.sync)
            Section(L("Setup", "Einrichtung")) {
                Button(L("Open Setup Guide Again", "Einrichtung erneut öffnen")) { model.settings.onboarded = false }
            }
            Section(L("More file types", "Weitere Dateitypen")) {
                ForEach(model.settings.customExtensions.sorted { $0.key < $1.key }, id: \.key) { ext, category in
                    LabeledContent("." + ext) {
                        Text(category.title)
                        Button { model.settings.customExtensions[ext] = nil } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(L("Remove", "Entfernen"))
                    }.labeledContentStyle(ButtonRow())
                }
                HStack {
                    TextField(L("Extension", "Endung"), text: $newExtension, prompt: Text("xyz"))
                    Picker("", selection: $newCategory) { ForEach(MediaCategory.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                    Button(L("Add", "Hinzufügen")) { for e in parseExtensions(newExtension) { model.settings.customExtensions[e] = newCategory }; newExtension = "" }.disabled(parseExtensions(newExtension).isEmpty)
                }
            }
            HelpSection()
            Section("Updates") {
                if Updates.shared.isAvailable {
                    Toggle(L("Check for updates automatically", "Automatisch nach Updates suchen"), isOn: $autoCheck).onChange(of: autoCheck) { _, v in Updates.shared.automatic = v }
                    Toggle(L("Install updates automatically", "Updates automatisch installieren"), isOn: $autoInstall).onChange(of: autoInstall) { _, v in Updates.shared.installs = v }.disabled(!autoCheck)
                    Button(L("Check Now", "Jetzt suchen")) { Updates.shared.check() }
                } else { Text(L("This build does not update itself.", "Diese Version aktualisiert sich nicht selbst.")).foregroundStyle(.secondary) }
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
            }
        }.settingsForm().frame(maxWidth: 760).padding(.horizontal, 28)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
