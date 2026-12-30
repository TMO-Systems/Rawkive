import AppKit
import RawkiveCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Before a card is inserted

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var gone: UUID?

    var body: some View {
        @Bindable var model = model
        let selected = model.pickedProfile ?? model.defaultProfile.id
        Page {
            Columns(bases: (380, 340), gap: 48) {
                CardStage(lift: 18, title: L("Insert an SD card", "SD-Karte einstecken"), text: L("Rawkive recognizes the card and sorts everything into your template.", "Rawkive erkennt die Karte und sortiert alles in deine Vorlage."), dashed: true) { SearchCards() }
                VStack(alignment: .leading, spacing: 32) {
                    ProjectBlock(title: L("Next project", "Nächstes Projekt"), text: $model.nextProject, existing: $model.nextExisting, profile: model.profiles.first { $0.id == selected } ?? model.defaultProfile)
                    TemplatePicker(selected: selected) { model.pickedProfile = $0.id }
                    let recent = model.history.filter { $0.kind == .copy }.prefix(3)
                    if !recent.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Heading(L("Recent imports", "Letzte Importe")).padding(.bottom, 2)
                            ForEach(Array(recent)) { e in
                                Button { gone = nil; if let f = projectFolder(e), !showFolder(f) { gone = e.id } } label: {
                                    HStack(spacing: 16) {
                                        Text(e.project.isEmpty ? e.card : e.project).lineLimit(1).truncationMode(.middle).foregroundStyle(Theme.text)
                                        Spacer(minLength: 0)
                                        Text(gone == e.id ? L("Folder or drive is missing", "Ordner oder Laufwerk fehlt") : e.date.formatted(date: .abbreviated, time: .omitted) + ", " + files(e.copied)).foregroundStyle(gone == e.id ? Theme.accent : Theme.muted)
                                    }.frame(height: 49.5).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if e.id != recent.last?.id { Line() }
                            }
                        }
                    }
                }
            }.frame(maxHeight: .infinity)
        }
    }
}

/// For cards that were connected before or did not appear.
struct SearchCards: View {
    @Environment(AppModel.self) private var model
    @State private var none = false
    var body: some View {
        VStack(spacing: 8) {
            Button(L("Look for cards again", "Karten neu suchen")) {
                model.lookForCards()
                none = false
                Task { try? await Task.sleep(for: .seconds(0.4)); none = model.page == .home }
            }.buttonStyle(QuietButton()).font(.lexend(14))
            Text(L("No card found.", "Keine Karte gefunden.")).font(.lexend(13)).foregroundStyle(Theme.muted).opacity(none ? 1 : 0)
        }
    }
}

/// Opens a folder in the Finder. One that macOS takes for a program is only shown, never started.
@MainActor @discardableResult func showFolder(_ url: URL) -> Bool {
    guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]), v.isDirectory == true else { return false }
    if v.isPackage == true { NSWorkspace.shared.activateFileViewerSelecting([url]); return true }
    return NSWorkspace.shared.open(url)
}

/// The folder named after the project, or the first one files went to.
func projectFolder(_ e: HistoryEntry) -> URL? {
    guard let first = e.folders.sorted().first else { return nil }
    return projectFolder(first, named: e.project)
}
func projectFolder(_ path: String, named name: String) -> URL {
    var url = URL(fileURLWithPath: path)
    while url.path != "/" { if url.lastPathComponent == name { return url }; url.deleteLastPathComponent() }
    return URL(fileURLWithPath: path)
}

/// The large area on the left with the card.
struct CardStage<Actions: View>: View {
    var lift: CGFloat
    let title: String
    let text: String
    var dashed = false
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 36) {
            // The design leaves room for the raised card above the folder.
            Mark(folder: .waiting, lift: lift, width: 149).padding(.top, 38).padding(.bottom, 4)
            VStack(spacing: 10) {
                PageTitle(title).multilineTextAlignment(.center)
                Text(text).foregroundStyle(Theme.muted).lineSpacing(3).multilineTextAlignment(.center).frame(maxWidth: 300).fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .padding(.horizontal, 32).padding(.vertical, 40)
        .frame(maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .background {
            if dashed { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
            else { RoundedRectangle(cornerRadius: 16).fill(Theme.panel) }
        }
    }
}

/// Name a new project or continue one that exists.
struct ProjectBlock: View {
    let title: String
    @Binding var text: String
    @Binding var existing: String?
    let profile: Profile
    var height: CGFloat = 48
    /// An import was started without a name.
    var missing = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Heading(title) }
            HStack(spacing: 8) {
                TextField("", text: Binding(get: { existing ?? text }, set: { if $0 != existing { text = $0; existing = nil } }),
                          prompt: Text(L("e.g. Wedding Miller", "z. B. Hochzeit Meyer")).foregroundStyle(Theme.muted))
                    .accessibilityLabel(L("Project", "Projekt")).field(height: height)
                    .overlay { if missing { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 2).allowsHitTesting(false) } }
                    .overlay(alignment: .trailing) {
                        let found = existingProjects(profile)
                        if !found.isEmpty {
                            Menu {
                                Section(L("Continue a project", "Projekt weiterführen")) { ForEach(found.prefix(40), id: \.self) { name in Button(name) { existing = name } } }
                            } label: { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).frame(width: height, height: height).contentShape(Rectangle()) }
                                .menuStyle(.button).buttonStyle(QuietButton()).menuIndicator(.hidden).fixedSize()
                                .accessibilityLabel(L("Choose an existing project", "Vorhandenes Projekt wählen"))
                        }
                    }
            }
            if let existing, existing == model.lastProject?.folder {
                HStack {
                    Text(L("Goes on with the last project", "Weiter mit dem letzten Projekt") + (model.pickedProfile == profile.id ? L(", template “\(profile.name)”", ", Vorlage „\(profile.name)“") : "")).foregroundStyle(Theme.muted)
                    Spacer()
                    Button(L("New Project", "Neues Projekt")) { self.existing = nil; text = "" }.buttonStyle(QuietButton())
                }.font(.lexend(13))
            }
        }
    }
}

/// Asks before files end up in a folder without a project name.
struct NameNote: View {
    let session: CardSession
    var body: some View {
        if session.askingForName {
            VStack(alignment: .leading, spacing: 8) {
                Notice(text: L("The project name is missing. Without it, the files go to “\(session.projectTitle)”.", "Der Projektname fehlt. Ohne ihn landen die Dateien in „\(session.projectTitle)“."), icon: "exclamationmark.triangle.fill")
                Button(L("Import Without a Name", "Ohne Namen importieren")) { Task { await session.startWithoutName() } }.buttonStyle(SideButton(height: 36))
            }
        }
    }
}

struct PrivacyButton: View {
    var height: CGFloat = 48
    var body: some View {
        Button(L("Open System Settings", "Systemeinstellungen öffnen")) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
        }.buttonStyle(MainButton(height: height))
    }
}

/// A damaged card must never look finished.
struct UnreadableNote: View {
    let session: CardSession
    var body: some View {
        if let n = session.contents?.unreadable.count, n > 0 {
            Notice(text: L("Parts of this card could not be read (\(n)). Do not erase it before you have checked it.", "Teile dieser Karte sind nicht lesbar (\(n)). Lösche oder formatiere sie nicht, bevor du sie geprüft hast."), icon: "exclamationmark.triangle.fill")
                .help(session.contents?.unreadable.prefix(20).joined(separator: "\n") ?? "")
        }
    }
}

struct TemplatePicker: View {
    @Environment(AppModel.self) private var model
    let selected: UUID
    let pick: (Profile) -> Void
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Heading(L("Template", "Vorlage"))
                Spacer()
                if model.profiles.count > 3 {
                    Button(all ? L("Show fewer", "Weniger anzeigen") : L("Show all \(model.profiles.count)", "Alle \(model.profiles.count) anzeigen")) { withAnimation(.easeOut(duration: 0.25)) { all.toggle() } }.buttonStyle(QuietButton()).font(.lexend(13))
                }
            }
            VStack(spacing: 8) { ForEach(shown) { row($0) } }
        }
    }

    /// Three templates, and always the selected one.
    private var shown: [Profile] {
        guard !all, model.profiles.count > 3 else { return model.profiles }
        let first = Array(model.profiles.prefix(3))
        guard !first.contains(where: { $0.id == selected }), let s = model.profiles.first(where: { $0.id == selected }) else { return first }
        return [s] + first.prefix(2)
    }

    private func count(_ p: Profile) -> String {
        let n = ([p.folders] + p.places.map(\.folders)).flatMap { $0.flat() }.filter { !$0.node.contains(.project) }.count
        return n == 0 ? L("No subfolders", "Ohne Unterordner") : folders(n)
    }

    private func row(_ p: Profile) -> some View {
        let on = p.id == selected
        return Button { pick(p) } label: {
            HStack(spacing: 14) {
                FolderIcon(color: on ? Theme.accent : Theme.idle)
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.name).font(.lexend(15, .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(count(p)).font(.lexend(13)).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).frame(height: 60)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle()).animation(.easeOut(duration: 0.2), value: on)
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: One card

struct CardView: View {
    @Bindable var session: CardSession
    @State private var tidying = false

    private var screen: Int {
        switch session.phase {
        case .scanning where session.result == nil: 0
        case .failed: 1
        case .copying: 2
        case .comparing: 3
        case .deleting: 4
        default: session.result != nil ? 5 : tidying && session.mounted ? 6 : 7
        }
    }

    var body: some View {
        Group {
            switch screen {
            case 0: note(L("Reading card", "Karte wird gelesen"), session.volume.name)
                .task { if !session.volume.isCard, session.contents == nil { await session.scan(first: true) } }
            case 1: note(L("Card could not be read", "Karte nicht lesbar"), failure)
            case 2: CopyingView(session: session)
            case 3: ComparingView(session: session)
            case 4: note(L("Deleting originals", "Originale werden gelöscht"), L("Only files with a verified copy.", "Nur Dateien mit geprüfter Kopie."))
            case 5: ResultView(session: session)
            case 6: TidyView(session: session) { tidying = false }
            default: ReadyView(session: session) { tidying = true }
            }
        }.transition(.opacity).animation(.easeInOut(duration: 0.3), value: screen)
    }

    private var failure: String { if case .failed(let e) = session.phase { e } else { "" } }

    private func note(_ title: String, _ text: String) -> some View {
        Page {
            CardStage(lift: 0, title: title, text: text) {
                if screen == 1 {
                    if session.volume.blocked { PrivacyButton() }
                    Button(L("Read Again", "Neu einlesen")) { Task { await session.scan(first: session.contents == nil) } }.buttonStyle(SideButton())
                }
            }
        }
    }
}

struct ReadyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Bindable var session: CardSession
    let tidy: () -> Void
    @State private var inserted = false

    private var deletes: Bool { session.deletes }

    /// Everything this template would copy is already there.
    private var finished: Bool { session.nothingToDo && session.contents?.unreadable.isEmpty == true }

    var body: some View {
        let preview = session.preview
        GeometryReader { g in
            // The card stays in view while the settings scroll.
            HStack(spacing: g.size.width < 900 ? 32 : 48) {
                ScrollView {
                    stage(preview, low: g.size.height < 760).padding(.horizontal, 28).padding(.vertical, 24)
                        .frame(maxWidth: .infinity, minHeight: g.size.height - 80)
                }.scrollBounceBehavior(.basedOnSize).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.vertical, 40)
                ScrollView { settings(preview).padding(.vertical, 40) }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: .infinity)
            }.padding(.horizontal, g.size.width < 900 ? 36 : 48)
        }
    }

    private func stage(_ preview: (paths: [String], problem: String?), low: Bool) -> some View {
        VStack(spacing: low ? 20 : 28) {
            Mark(folder: finished ? .done : .waiting, lift: inserted || still ? 0 : 18, width: low ? 84 : 126).id(finished).padding(.top, low ? 12 : 30)
                .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.35).delay(0.15)) { inserted = true } }
            VStack(spacing: 8) {
                PageTitle(finished ? L("Already saved", "Schon gesichert") : session.volume.name, size: low ? 28 : 34).multilineTextAlignment(.center)
                Text(summary).foregroundStyle(Theme.muted).lineSpacing(3).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if finished {
                VStack(spacing: 10) {
                    Button(L("Check Contents", "Inhalt ganz prüfen")) { Task { await session.compare(with: session.mainFolders, backups: session.active.backups.map(\.url)); if session.comparison != nil { tidy() } } }.buttonStyle(SideButton(height: 44))
                        .help(L("Reads both completely and compares every byte", "Liest beides vollständig und vergleicht jedes Byte"))
                    Button(L("Import Anyway", "Trotzdem importieren")) { Task { await session.start(again: true) } }.buttonStyle(QuietButton()).font(.lexend(14))
                }
            } else {
                Button(deletes ? L("Import and Delete Originals", "Importieren und löschen") : L("Start Import", "Import starten")) { Task { await session.start() } }
                    .buttonStyle(MainButton()).keyboardShortcut(deletes ? nil : .defaultAction)
                    .disabled(preview.problem != nil || preview.paths.isEmpty || session.nothingToDo || session.askingAboutProtected)
            }
            ProtectedWarning(session: session).frame(maxWidth: 340)
            VStack(alignment: .leading, spacing: 0) {
                Line()
                Toggle(isOn: $session.job.deleteAfterCopy) {
                    Text(L("Delete originals", "Originale löschen"))
                    if session.volume.readOnly { Hint(L("The card is locked.", "Die Karte ist schreibgeschützt.")) }
                    else if session.job.deleteAfterCopy { DeleteHint(session: session) }
                }.padding(.vertical, 8).frame(minHeight: 48).disabled(session.volume.readOnly)
                Line()
                if session.asksAboutCloud {
                    CloudToggle(session: session).padding(.vertical, 8).frame(minHeight: 48)
                    Line()
                }
                if session.asksForProtected {
                    ProtectedToggles(profile: $session.job).padding(.vertical, 8).frame(minHeight: 48)
                    Line()
                }
                Toggle(L("Eject the card", "Karte auswerfen"), isOn: $session.job.ejectAfterCopy).frame(minHeight: 48)
                Line()
            }.frame(maxWidth: 340)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { links }.fixedSize()
                VStack(spacing: 8) { links }
            }.buttonStyle(QuietButton()).font(.lexend(14))
        }
    }

    @ViewBuilder private var links: some View {
        Button(L("Read again", "Neu einlesen")) { Task { await session.scan(first: false) } }.help(L("Reads the card once more, for example after you took new pictures", "Liest die Karte noch einmal, zum Beispiel nach neuen Aufnahmen"))
        Button(L("Compare and free up", "Abgleichen und leeren"), action: tidy)
        Button(L("Eject", "Auswerfen")) { Task { await session.eject() } }
    }

    private func settings(_ preview: (paths: [String], problem: String?)) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill") }
            UnreadableNote(session: session)
            if session.hasProject {
                VStack(alignment: .leading, spacing: 12) {
                    ProjectBlock(title: L("Project", "Projekt"), text: $session.project, existing: $session.existingProject, profile: session.job, missing: session.askingForName)
                    NameNote(session: session)
                }
            }
            TemplatePicker(selected: session.job.id) { session.use($0) }
            VStack(alignment: .leading, spacing: 12) {
                Heading(L("What to import?", "Was importieren?"))
                ChoiceField(session: session)
            }
            VStack(alignment: .leading, spacing: 12) {
                Heading(L("Location", "Speicherort"))
                if let p = preview.problem {
                    Notice(text: p, icon: "exclamationmark.triangle.fill")
                } else { KnownNote(session: session, hideButton: finished) }
                RunEditor(session: session)
            }
        }
    }

    /// What "already saved" is based on.
    private var proof: String {
        let n = session.inCloud
        if n == 0 { return L("Size, time and samples of the contents match.", "Größe, Zeit und Stichproben vom Inhalt stimmen überein.") }
        return L("Size and time match. \(n) of them \(n == 1 ? "is" : "are") only in the cloud, so the contents were not compared.", "Größe und Zeit stimmen überein. \(n) davon \(n == 1 ? "liegt" : "liegen") nur in der Cloud, dort wurde der Inhalt nicht verglichen.")
    }

    private var summary: String {
        guard let c = session.contents else { return "" }
        if finished {
            let left = session.notChosen + session.unknownLeft
            return [session.volume.name, L("All \(session.skipped.count) files are there\(session.leavesOut ? ", except in the backup that is left out" : session.active.backups.isEmpty ? "" : ", in all places").", "Alle \(session.skipped.count) Dateien sind da\(session.leavesOut ? ", nur nicht im ausgelassenen Backup" : session.active.backups.isEmpty ? "" : ", an allen Orten").") + " " + proof,
                    left == 0 ? "" : session.isPart ? L("Not selected: \(files(left))", "Nicht ausgewählt: \(files(left))") : L("Not part of this template: \(files(left))", "Nicht in dieser Vorlage: \(files(left))")].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        var lines = [[c.device == .unknown ? nil : c.device.title, c.model].compactMap { $0 }.joined(separator: " · "),
                     session.checking ? L("Checking what is already there…", "Es wird geprüft, was schon da ist …") : L("\(session.newFiles) new of \(session.total) files, \(bytes(session.newBytes))", "\(session.newFiles) neu von \(session.total) Dateien, \(bytes(session.newBytes))")]
        if session.notChosen > 0 { lines.append(session.notChosenText) }
        if session.unknownLeft > 0 { lines.append(L("Unknown, stays on the card: \(files(session.unknownLeft))", "Unbekannt, bleibt auf der Karte: \(files(session.unknownLeft))")) }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// What deleting needs, and which originals stay anyway.
struct DeleteHint: View {
    let session: CardSession
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.leavesOut { Hint(L("The originals stay this time, because a backup is left out.", "Die Originale bleiben diesmal, weil ein Backup ausgelassen wird.")) }
            else {
                Hint(session.job.deleteInCloud ? L("Only with a verified copy, or one that is only in the cloud. This cannot be undone.", "Nur mit geprüfter Kopie oder einer, die nur in der Cloud liegt. Das ist endgültig.")
                     : session.active.backups.isEmpty ? L("Only with a verified copy. This cannot be undone.", "Nur mit geprüfter Kopie. Das ist endgültig.") : L("Only if the main copy and every backup are verified. This cannot be undone.", "Nur wenn Hauptort und alle Backups geprüft sind. Das ist endgültig."))
                if session.inCloud > 0, !session.job.deleteInCloud { Hint(cloudKeeps(session.inCloud)) }
                if session.mainInCloud { Hint(L("The main place is in the cloud. Rawkive checks the copy on this Mac, not whether it is uploaded yet.", "Der Hauptort liegt in der Cloud. Rawkive prüft die Kopie auf diesem Mac, nicht ob sie schon hochgeladen ist.")) }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

/// Lets originals go although nobody can check their copies. For this import, or saved in the template.
struct CloudToggle: View {
    @Bindable var session: CardSession
    var body: some View {
        Toggle(isOn: $session.job.deleteInCloud) {
            Text(cloudChoice)
            if session.job.deleteInCloud {
                VStack(alignment: .leading, spacing: 6) {
                    if session.inCloud > 0 { Hint(cloudGoes(session.inCloud)) }
                    Hint(cloudRule)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Lets protected originals go, with or without a warning. For this import, or saved in the template.
struct ProtectedToggles: View {
    @Binding var profile: Profile
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $profile.deleteProtected) { Text(protectedChoice); Hint(protectedRule).fixedSize(horizontal: false, vertical: true) }
            if profile.deleteProtected {
                Toggle(isOn: $profile.warnProtected) {
                    Text(L("Warn before that", "Vorher warnen"))
                    Hint(profile.warnProtected ? L("Rawkive asks before every import that would delete protected originals.", "Rawkive fragt vor jedem Import nach, der geschützte Originale löschen würde.")
                         : L("Protected originals are deleted without asking again.", "Geschützte Originale werden ohne weitere Nachfrage gelöscht.")).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Asks before protected originals are deleted.
struct ProtectedWarning: View {
    let session: CardSession
    var body: some View {
        if session.askingAboutProtected {
            VStack(alignment: .leading, spacing: 10) {
                Notice(text: protectedGoes(session.protectedChosen), icon: "exclamationmark.triangle.fill")
                Button(L("Delete Protected Ones, Too", "Auch geschützte löschen")) { Task { await session.answerProtected(delete: true) } }.buttonStyle(SideButton(height: 36))
                Button(L("Keep Protected Ones", "Geschützte behalten")) { Task { await session.answerProtected(delete: false) } }.buttonStyle(SideButton(height: 36))
                Button(L("Cancel", "Abbrechen")) { session.cancelProtected() }.buttonStyle(QuietButton()).font(.lexend(13))
            }.onAppear { announce(protectedGoes(session.protectedChosen)) }
        }
    }
}

// MARK: While copying

struct CopyingView: View {
    @Bindable var session: CardSession

    var body: some View {
        let p = session.progress
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 8) {
                PageTitle(session.paused ? L("Import paused", "Import pausiert") : L("Importing", "Import läuft")).contentTransition(.opacity)
                Text(source).foregroundStyle(Theme.muted).lineLimit(1)
                if !session.homes.isEmpty { Text((session.roundTitle ?? L("To", "Nach")) + (session.roundTitle == nil ? " " : ", ") + targets.map { shortPath($0.path) }.joined(separator: ", ")).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle) }
                if let note = session.safeNote {
                    HStack(spacing: 16) {
                        Notice(text: note, icon: "checkmark.circle.fill")
                        if session.cardFree { ReleaseButton(session: session) }
                    }.padding(.top, 8)
                }
                if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill") }
            }
            Columns(bases: (340, 420), gap: 56, centered: true) {
                VStack(spacing: 28) {
                    Mark(folder: .filling(p.fraction), width: 252).accessibilityLabel(L("The folder fills up", "Der Ordner füllt sich"))
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text("\(percent(p.fraction)) %").font(.lexend(64, .semibold)).tracking(-1.9).contentTransition(.numericText(value: p.fraction)).animation(.easeOut(duration: 0.2), value: percent(p.fraction))
                        Text(left).foregroundStyle(Theme.muted)
                    }.lineLimit(1).fixedSize().frame(height: 64)
                }.frame(maxWidth: .infinity)
                TabPanel(title: session.projectTitle) {
                    let rows = session.rows
                    if rows.count > 6 { ScrollView { list(rows) }.frame(maxHeight: 400) } else { list(rows) }
                }
            }.frame(maxHeight: .infinity)
            VStack(spacing: 24) {
                Line()
                HStack(spacing: 12) {
                    Text(L("\(p.doneFiles) of \(p.totalFiles) files, \(amount)", "\(p.doneFiles) von \(p.totalFiles) Dateien, \(amount)") + (session.speed.map { ", \(bytes($0))/s" } ?? "")).foregroundStyle(Theme.muted)
                    Spacer()
                    Button(L("Cancel", "Abbrechen")) { session.stop() }.buttonStyle(SideButton())
                    Button { session.togglePause() } label: { Text(session.paused ? L("Resume", "Fortsetzen") : L("Pause", "Pausieren")).frame(minWidth: 84) }.buttonStyle(MainButton())
                }
            }
        }.padding(.horizontal, 48).padding(.vertical, 40)
    }

    private var targets: [URL] {
        guard let p = session.progress.place else { return session.homes + session.backupHomes.flatMap(\.folders) }
        return p == 0 ? session.homes : session.backupHomes.indices.contains(p - 1) ? session.backupHomes[p - 1].folders : []
    }

    private func list(_ rows: [FolderRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { r in
                HStack(spacing: 14) {
                    FolderIcon(color: r.progress.files == 0 ? Theme.border : Theme.accent)
                    VStack(spacing: 6) {
                        HStack(spacing: 12) {
                            Text(r.name).font(.lexend(15, .medium)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(info(r)).font(.lexend(14)).foregroundStyle(Theme.muted)
                        }
                        if r.progress.files > 0, !r.isFull { Bar(fraction: r.fraction).transition(.opacity) }
                    }
                }.frame(height: 64).animation(.easeOut(duration: 0.25), value: r.isFull)
                if r.id != rows.last?.id { Line() }
            }
        }.padding(.horizontal, 24).padding(.vertical, 8)
    }

    private func info(_ r: FolderRow) -> String {
        if r.progress.files == 0 { return L("created", "angelegt") }
        return r.isFull ? files(r.progress.files) + " ✓" : L("\(r.progress.doneFiles) of \(r.progress.files)", "\(r.progress.doneFiles) von \(r.progress.files)")
    }

    private var left: String {
        if session.paused { return L("paused", "pausiert") }
        guard let t = session.clock.remaining(session.progress.fraction) else { return L("starting", "startet") }
        return L("\(duration(t)) left", "noch \(duration(t))")
    }

    /// The engine counts reading back as work too. People expect the size of their files.
    /// The size of this import. With a comparison every file is read twice.
    private var total: Int64 { session.progress.size }

    private var source: String {
        let size = session.progress.totalFiles > 0 ? ", " + files(session.progress.totalFiles) + ", " + bytes(total) : ""
        return session.volume.name + size + L(", with template “\(session.job.name)”", ", mit Vorlage „\(session.job.name)“")
    }

    private var amount: String {
        let done = bytes(Int64(Double(total) * session.progress.roundFraction))
        return L("\(done) of \(bytes(total))", "\(done) von \(bytes(total))")
    }
}

/// Ejects the card while the backups go on.
struct ReleaseButton: View {
    let session: CardSession
    var height: CGFloat = 36
    var body: some View {
        Button(L("Eject the Card", "Karte auswerfen")) { Task { await session.releaseCard() } }.buttonStyle(SideButton(height: height)).disabled(session.releasing || session.paused)
    }
}

struct Bar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Theme.empty)
            Capsule().fill(Theme.accent).frame(width: g.size.width * fraction).animation(.linear(duration: 0.25), value: fraction)
        }.frame(height: 4).accessibilityElement().accessibilityLabel(L("Progress", "Fortschritt")).accessibilityValue("\(percent(fraction)) %")
    }
}

struct ComparingView: View {
    @Bindable var session: CardSession
    var body: some View {
        Page {
            VStack(spacing: 28) {
                Mark(folder: .filling(session.progress.fraction), width: 189)
                PageTitle(L("Comparing contents", "Inhalte werden verglichen"))
                Text(L("\(session.progress.doneFiles) of \(session.progress.totalFiles) files", "\(session.progress.doneFiles) von \(session.progress.totalFiles) Dateien")).foregroundStyle(Theme.muted)
                Button(L("Cancel", "Abbrechen")) { session.stop() }.buttonStyle(SideButton())
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: Afterwards

struct ResultView: View {
    @Bindable var session: CardSession
    @State private var details = false

    var body: some View {
        let r = session.result ?? CopyResult()
        Page {
            Columns(bases: (340, 420), gap: 56, centered: true) {
                Mark(folder: r.isComplete ? .done : .filling(session.progress.fraction), width: 240).frame(maxWidth: .infinity)
                    .accessibilityLabel(r.isComplete ? L("Import complete", "Import vollständig") : L("Import incomplete", "Import unvollständig"))
                VStack(alignment: .leading, spacing: 32) {
                    VStack(alignment: .leading, spacing: 12) {
                        PageTitle(session.resultTitle(r), size: 44).fixedSize(horizontal: false, vertical: true)
                        Text(explanation(r)).font(.lexend(17)).foregroundStyle(Theme.muted).lineSpacing(3).frame(maxWidth: 430, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                    if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill") }
                    if r.isComplete { LeftBehindNote(session: session) }
                    AfterNotes(session: session, result: r)
                    VStack(spacing: 0) {
                        Line()
                        fact(L("Project", "Projekt"), session.projectTitle)
                        fact(compared ? L("Copied and verified", "Kopiert und geprüft") : L("Copied", "Kopiert"), "\(files(r.copied)), \(bytes(r.copiedBytes))")
                        ForEach(session.backupStates(r), id: \.id) { fact($0.name, $0.state) }
                        fact(L("Already there, skipped", "Schon vorhanden, übersprungen"), files(r.alreadyThere))
                        if let d = session.deletion { fact(L("Deleted from the card", "Von der Karte gelöscht"), "\(files(d.deleted)), \(bytes(d.deletedBytes))" + (d.kept.isEmpty ? "" : L(", \(d.kept.count) kept", ", \(d.kept.count) behalten"))) }
                        fact(L("Duration", "Dauer"), duration(session.clock.elapsed) + (session.speed.map { ", \(bytes($0))/s" } ?? ""))
                    }
                    let problems = r.problems + (session.deletion?.kept ?? [])
                    if !problems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Button(details ? L("Hide problems", "Probleme ausblenden") : problems.count == 1 ? L("Show 1 problem", "1 Problem anzeigen") : L("Show \(problems.count) problems", "\(problems.count) Probleme anzeigen")) { withAnimation { details.toggle() } }.buttonStyle(QuietButton())
                            if details { FailureRows(list: problems).font(.lexend(13)) }
                        }
                    }
                    Flow(gap: 12) {
                        if !r.isComplete, session.mounted { Button(L("Import the Rest", "Rest importieren")) { Task { await session.importRest() } }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction) }
                        if !r.folders.isEmpty {
                            let open = Button(session.homes.count > 1 ? L("Open Project Folders", "Projektordner öffnen") : L("Open Project Folder", "Projektordner öffnen")) { session.openFolders() }
                            if r.isComplete { open.buttonStyle(MainButton()).keyboardShortcut(.defaultAction) } else { open.buttonStyle(SideButton()) }
                        }
                        if !r.folders.isEmpty { OpenWithButton(session: session) }
                        if session.mounted { Button(L("Eject", "Auswerfen")) { Task { await session.eject() } }.buttonStyle(SideButton()) }
                        Button(session.mounted ? L("To Card", "Zur Karte") : L("Next Card", "Nächste Karte")) { session.finish() }.buttonStyle(SideButton())
                    }
                }
            }.frame(maxHeight: .infinity)
        }
    }

    private var compared: Bool { session.job.verifyCopies || session.deletion != nil }

    private func explanation(_ r: CopyResult) -> String {
        var parts: [String] = []
        if r.isComplete {
            if session.everythingVerified { parts.append(L("Every photo, video and audio file on this card has \(session.backupHomes.isEmpty ? "a verified copy" : "\(session.backupHomes.count + 1) verified copies").", "Alle Fotos, Videos und Tonaufnahmen dieser Karte sind \(session.backupHomes.isEmpty ? "" : "\(session.backupHomes.count + 1)-mal ")geprüft gesichert.")) }
            else if r.copied > 0 { parts.append(compared ? L("Every copied file was compared with the original on the card.", "Jede kopierte Datei wurde mit dem Original auf der Karte verglichen.") : L("The copies were not compared with the originals.", "Die Kopien wurden nicht mit den Originalen verglichen.")) }
        } else {
            if !r.unreadable.isEmpty { parts.append(L("Parts of the card could not be read. Do not erase it.", "Teile der Karte waren nicht lesbar. Lösche oder formatiere sie nicht.")) }
            let backups = r.backupFailures()
            if !r.cancelled, backups > 0 { parts.append(L("A backup is missing for \(files(backups)).", backups == 1 ? "Bei 1 Datei fehlt ein Backup." : "Bei \(backups) Dateien fehlt ein Backup.") + (r.mainFailures == 0 ? L(" The main place is complete. Nothing was deleted from the card.", " Der Hauptort ist vollständig. Von der Karte wurde nichts gelöscht.") : "")) }
            if session.mounted, r.cancelled || !r.failures.isEmpty { parts.append(L("“Import the Rest” skips finished files.", "„Rest importieren“ überspringt fertige Dateien.")) }
            if r.cancelled || r.mainFailures > 0 { parts.append(r.cancelled ? L("Files that are already copied stay in the project.", "Bereits kopierte Dateien bleiben im Projekt.") : L("Not copied: \(files(r.mainFailures)). Nothing was deleted from the card.", "Nicht kopiert: \(files(r.mainFailures)). Von der Karte wurde nichts gelöscht.")) }
        }
        parts.append(session.cardNote(r))
        return parts.joined(separator: " ")
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(name).foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Text(value).font(.lexend(15, .medium)).multilineTextAlignment(.trailing).lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(value)
            }.padding(.vertical, 8).frame(minHeight: 54)
            Line()
        }
    }
}

/// Backups that are still missing, sources that failed and originals that stay.
struct AfterNotes: View {
    let session: CardSession
    let result: CopyResult
    var body: some View {
        if !session.missedBackups.isEmpty {
            let names = session.missedBackups.map { "“" + driveName($0.path) + "”" }.joined(separator: ", "), german = session.missedBackups.map { "„" + driveName($0.path) + "“" }.joined(separator: ", ")
            Notice(text: L("No backup on \(names) yet. Connect the drive and insert this card again, and Rawkive adds what is missing.", "Auf \(german) fehlt das Backup noch. Schließ das Laufwerk an und steck diese Karte wieder ein, dann holt Rawkive es nach."), icon: "externaldrive.fill")
        }
        if let note = session.sourceNote(result) { Notice(text: note, icon: "arrow.triangle.2.circlepath") }
        if result.cloudOnly > 0 { Notice(text: cloudKeeps(result.cloudOnly, allowed: session.job.deleteInCloud), icon: "icloud") }
        if session.deletion != nil, session.keptProtected > 0 { Notice(text: protectedStays(session.keptProtected), icon: "lock.fill") }
        if session.deletion != nil, session.deletedUnread > 0 {
            let n = session.deletedUnread
            Notice(text: L("\(files(n)) deleted whose copy is only in the cloud. As you chose, that copy was not checked.", n == 1 ? "1 Original wurde gelöscht, dessen Kopie nur in der Cloud liegt. Die Kopie wurde nicht geprüft, wie von dir gewählt." : "\(n) Originale wurden gelöscht, deren Kopie nur in der Cloud liegt. Die Kopien wurden nicht geprüft, wie von dir gewählt."), icon: "icloud")
        }
    }
}

/// Hands the finished project to the app the user works with.
struct OpenWithButton: View {
    @Environment(AppModel.self) private var model
    let session: CardSession
    private var app: URL? { model.mac.openWith.map { URL(fileURLWithPath: $0) }.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }

    var body: some View {
        HStack(spacing: 12) {
            if let app {
                let name = app.deletingPathExtension().lastPathComponent
                Button(L("Open in \(name)", "In \(name) öffnen")) { session.openFolders(with: app) }.buttonStyle(SideButton())
                Button(L("Other App", "Andere App"), action: choose).buttonStyle(QuietButton()).font(.lexend(14))
            } else { Button(L("Open in App…", "In App öffnen …"), action: choose).buttonStyle(SideButton()) }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = L("Which app should open your projects?", "Welche App soll deine Projekte öffnen?")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.mac.openWith = url.path
        session.openFolders(with: url)
    }
}
