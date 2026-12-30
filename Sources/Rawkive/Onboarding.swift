import AppKit
import RawkiveCore
import ServiceManagement
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.settings.onboarded { MainView() } else { OnboardingView(model: model) }
    }
}

@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns a message if macOS did not accept the change.
    static func set(_ on: Bool) -> String? {
        guard on != isOn else { return nil }
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { return error.localizedDescription }
        return on && !isOn ? L("Allow Rawkive under Login Items in System Settings.", "Erlaube Rawkive in den Systemeinstellungen unter „Anmeldeobjekte“.") : nil
    }
}

/// What the guide asks. Only answers that change are written to the profiles.
struct SetupAnswers: Equatable {
    var folder: String
    /// Nil keeps folders that were arranged by hand.
    var levels: [FolderLevel]?
    var delete: Bool
    var eject: Bool

    init(_ p: Profile) { folder = p.basePath; levels = Self.layouts.first { Self.arrange(p.folders, $0).looksLike(p.folders) }; delete = p.deleteAfterCopy; eject = p.ejectAfterCopy }

    static let layouts: [[FolderLevel]] = [[.project, .type], [.project, .day, .type], [.project, .year, .day, .type], [.year, .day, .type], [.project]]

    /// The folders of a template in another structure. Their names and file types stay.
    static func arrange(_ tree: [FolderNode], _ levels: [FolderLevel]) -> [FolderNode] {
        let all = tree.flat().map(\.node)
        let types = all.filter { $0.hasTypes || ($0.staysEmpty && $0.template.tokens.isEmpty) }.map { n in
            let named = tree.path { $0.id == n.id }?.last { $0.template.tokens.isEmpty }
            var t = TypeFolder(name: named?.name ?? n.name, categories: n.categories, extensions: n.extensions)
            t.id = named?.id ?? n.id
            return t
        }
        // Templates for drones and action cams keep their folder per camera model.
        var levels = levels
        if all.contains(where: { $0.contains(.camera) && !$0.contains(.project) }) { levels.insert(.device, at: levels.firstIndex(of: .type) ?? levels.count) }
        return .tree(levels, projectName: all.first { $0.contains(.project) }?.name ?? "{project}", folders: types)
    }

    func apply(to p: inout Profile, since old: SetupAnswers) {
        if folder != old.folder, p.basePath == old.folder || p.basePath.isEmpty { p.basePath = folder }
        if let levels, levels != old.levels { p.folders = Self.arrange(p.folders, levels) }
        if delete != old.delete { p.deleteAfterCopy = delete }
        if eject != old.eject { p.ejectAfterCopy = eject }
    }
}

struct OnboardingView: View {
    private let model: AppModel
    @State private var before: SetupAnswers
    @State private var answers: SetupAnswers
    @State private var step = 0
    @State private var login: Bool
    @State private var loginError: String?
    @State private var autoInstall = Updates.shared.installs

    private static let count = 6

    init(model: AppModel) {
        self.model = model
        let current = SetupAnswers(model.defaultProfile)
        _before = State(initialValue: current)
        _answers = State(initialValue: current)
        // Suggested on first start, nothing is switched on before the last step.
        _login = State(initialValue: LoginItem.isOn || model.history.isEmpty)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 40) {
                Wordmark()
                Mark(folder: step == Self.count - 1 ? .done : .filling(Double(step) / Double(Self.count - 1)), width: 189)
            }.frame(maxHeight: .infinity).frame(width: 380).background(Theme.panel)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Step \(step + 1) of \(Self.count)", "Schritt \(step + 1) von \(Self.count)")).foregroundStyle(Theme.muted)
                    PageTitle(title)
                    Text(intro).font(.lexend(17)).foregroundStyle(Theme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 72).padding(.horizontal, 20)
                Form { content }.settingsForm().id(step).transition(.opacity)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    if step > 0 { Button(L("Back", "Zurück")) { go(-1) }.buttonStyle(SideButton()) }
                    Spacer()
                    if step < Self.count - 1 {
                        Button(L("Continue", "Weiter")) { go(1) }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(step == 1 && answers.folder.isEmpty)
                    } else {
                        Button(L("Get Started", "Loslegen")) { finish() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
                    }
                }.padding(.horizontal, 20).padding(.bottom, 40)
            }.frame(maxWidth: 640).padding(.horizontal, 28).frame(maxWidth: .infinity)
        }.frame(minWidth: 1000, minHeight: 680).background(Theme.bg)
    }

    private func go(_ by: Int) { withAnimation(.easeInOut(duration: 0.25)) { step += by } }

    private var title: String {
        switch step {
        case 0: L("Welcome to Rawkive", "Willkommen bei Rawkive")
        case 1: L("Where should it all go?", "Wohin mit den Aufnahmen?")
        case 2: L("How should it be sorted?", "Wie soll sortiert werden?")
        case 3: L("When you insert a card", "Wenn du eine Karte einsteckst")
        case 4: L("After copying", "Nach dem Kopieren")
        default: L("Ready", "Alles bereit")
        }
    }

    private var intro: String {
        switch step {
        case 0: L("Insert a card, pick a project, copy. Rawkive checks every file.", "Karte einstecken, Projekt wählen, kopieren. Rawkive prüft jede Datei.")
        case 1: L("Rawkive creates your projects in this folder.", "In diesem Ordner legt Rawkive deine Projekte an.")
        case 2: L("You can change this later, for each template and each run.", "Das kannst du später ändern, je Vorlage und je Vorgang.")
        case 3: L("Rawkive can wait in the background, so it notices every card.", "Rawkive kann im Hintergrund warten und bemerkt dann jede Karte.")
        case 4: L("By default, Rawkive never changes anything on your card.", "Ab Werk verändert Rawkive nichts auf deiner Karte.")
        default: L("Check your choices. Nothing is applied until you click “Get Started”.", "Prüfe deine Auswahl. Erst mit „Loslegen“ wird sie übernommen.")
        }
    }

    @ViewBuilder private var content: some View {
        @Bindable var model = model
        switch step {
        case 0:
            Section {
                point("sdcard", L("Knows your card", "Erkennt deine Karte"), L("Cameras, drones, 360° cameras and action cams each load their own template.", "Kameras, Drohnen, 360°-Kameras und Actioncams laden jeweils ihre eigene Vorlage."))
                point("checkmark.shield", L("Checks every copy", "Prüft jede Kopie"), L("Each copy is read back and compared. Existing files are never replaced.", "Jede Kopie wird zurückgelesen und verglichen. Vorhandene Dateien werden nie ersetzt."))
                point("sparkles.rectangle.stack", L("Tidies up", "Räumt auf"), L("Shows what is still missing elsewhere and deletes only what is saved.", "Zeigt, was anderswo noch fehlt, und löscht nur, was gesichert ist."))
            }
            Section {
                LabeledContent(L("Already using Rawkive on another Mac?", "Rawkive läuft schon auf einem anderen Mac?")) {
                    Button(L("Use Its Configuration…", "Config-Datei übernehmen …")) {
                        guard model.sync.open(replaceMine: true) else { return }
                        // Folders and sorting come from the file. What concerns this Mac is still asked.
                        before = SetupAnswers(model.defaultProfile); answers = before
                        go(3)
                    }
                }.labeledContentStyle(ButtonRow())
            }
        case 1:
            Section { FolderField(title: L("Folder", "Speicherort"), path: $answers.folder) } footer: {
                Text(L("An external drive works too, as long as it is connected when you copy.", "Auch ein externes Laufwerk ist möglich, solange es beim Kopieren angeschlossen ist.")).foregroundStyle(.secondary)
            }
        case 2:
            Section {
                Picker(L("Folders", "Ordner"), selection: $answers.levels) {
                    ForEach(SetupAnswers.layouts, id: \.self) { Text(example($0)).tag(Optional($0)) }
                    if before.levels == nil { Text(L("Keep my own folders", "Meine eigenen Ordner behalten")).tag([FolderLevel]?.none) }
                }.pickerStyle(.radioGroup)
            }
            Section {
                Toggle(isOn: $model.settings.detectProfile) {
                    Text(L("Detect the device and load its template", "Gerät erkennen und passende Vorlage laden"))
                    Hint(L("Drones and action cams also get a folder per camera model.", "Drohnen und Actioncams bekommen zusätzlich einen Ordner je Kameramodell."))
                }
            }
        case 3:
            Section {
                Toggle(isOn: $login) {
                    Text(L("Start at login", "Beim Anmelden starten"))
                    Hint(L("Only the menu bar icon is visible until you insert a card.", "Bis du eine Karte einsteckst, siehst du nur das Symbol in der Menüleiste."))
                }
                Picker(L("New card", "Neue Karte"), selection: $model.settings.insertAction) {
                    Text(L("Small window at the top of the screen", "Kleines Fenster oben am Bildschirm")).tag(AppSettings.InsertAction.panel)
                    Text(L("Open the main window", "Hauptfenster öffnen")).tag(AppSettings.InsertAction.window)
                    Text(L("Show notification", "Mitteilung zeigen")).tag(AppSettings.InsertAction.notification)
                    Text(L("Copy right away", "Sofort kopieren")).tag(AppSettings.InsertAction.copy)
                    Text(L("Do nothing", "Nichts tun")).tag(AppSettings.InsertAction.nothing)
                }
            } footer: {
                Text(L("macOS asks once whether Rawkive may read removable drives. Please allow it.", "macOS fragt einmal, ob Rawkive auf Wechselmedien zugreifen darf. Bitte erlaube es.")).foregroundStyle(.secondary)
            }
        case 4:
            Section {
                Toggle(isOn: $answers.delete) {
                    Text(L("Delete originals from the card", "Originale von der Karte löschen"))
                    Hint(L("Only files with a verified copy. This cannot be undone.", "Nur Dateien mit geprüfter Kopie. Das lässt sich nicht rückgängig machen."))
                }
                Toggle(L("Eject the card", "Karte auswerfen"), isOn: $answers.eject)
            } footer: {
                Text(L("You can switch both for every single run.", "Beides kannst du bei jedem Vorgang umschalten.")).foregroundStyle(.secondary)
            }
        default:
            Section {
                LabeledContent(L("Folder", "Speicherort"), value: shortPath(answers.folder))
                LabeledContent(L("Sorted by", "Sortierung"), value: answers.levels.map(example) ?? L("My own folders", "Eigene Ordner"))
                LabeledContent(L("Start at login", "Beim Anmelden starten"), value: yes(login))
                LabeledContent(L("Delete originals", "Originale löschen"), value: yes(answers.delete))
            }
            if Updates.shared.isAvailable { Section { Toggle(L("Install updates automatically", "Updates automatisch installieren"), isOn: $autoInstall) } }
            if let loginError {
                Section {
                    Notice(text: loginError, icon: "exclamationmark.triangle.fill")
                    Button(L("Open Login Items Settings", "Einstellungen für Anmeldeobjekte öffnen")) { SMAppService.openSystemSettingsLoginItems() }
                    Text(L("Click “Get Started” to continue without it.", "Mit „Loslegen“ machst du ohne Autostart weiter.")).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        Label { Text(title).font(.lexend(15, .medium)); Text(text).foregroundStyle(.secondary) } icon: { Image(systemName: icon).foregroundStyle(Theme.accent) }.padding(.vertical, 4)
    }

    private func yes(_ on: Bool) -> String { on ? L("Yes", "Ja") : L("No", "Nein") }

    private func example(_ levels: [FolderLevel]) -> String {
        levels.map {
            switch $0 {
            case .project: L("Wedding Miller", "Hochzeit Meyer")
            case .year: "2027"
            case .month: "05"
            case .day: "2027-05-14"
            case .type: L("Photos", "Fotos")
            case .device: "DJI Mini 4"
            }
        }.joined(separator: " › ")
    }

    private func finish() {
        // A second click after a problem continues without starting at login.
        if loginError == nil {
            loginError = LoginItem.set(login)
            if loginError != nil { login = false; return }
        }
        for i in model.profiles.indices { answers.apply(to: &model.profiles[i], since: before) }
        if Updates.shared.isAvailable { Updates.shared.installs = autoInstall }
        model.settings.onboarded = true
        model.page = model.currentCard.map { .card($0.id) } ?? .home
    }
}
