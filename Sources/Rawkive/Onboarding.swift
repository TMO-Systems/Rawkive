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
    var levels: [FolderLevel]
    var delete: Bool
    var eject: Bool

    init(_ p: Profile) { folder = p.basePath; levels = p.levels; delete = p.deleteAfterCopy; eject = p.ejectAfterCopy }

    func apply(to p: inout Profile, since old: SetupAnswers) {
        if folder != old.folder, p.basePath == old.folder || p.basePath.isEmpty { p.basePath = folder }
        if levels != old.levels {
            // Drones and action cams keep their folder per camera model.
            let device = p.levels.contains(.device)
            p.levels = levels
            if device, !levels.contains(.device) { p.levels.insert(.device, at: levels.firstIndex(of: .type) ?? levels.count) }
        }
        if delete != old.delete { p.deleteAfterCopy = delete }
        if eject != old.eject { p.ejectAfterCopy = eject }
    }
}

struct OnboardingView: View {
    private let model: AppModel
    private let before: SetupAnswers
    @State private var answers: SetupAnswers
    @State private var step = 0
    @State private var login: Bool
    @State private var loginError: String?
    @State private var autoInstall = Updates.shared.installs

    private static let count = 6
    private static let layouts: [[FolderLevel]] = [[.project, .type], [.project, .day, .type], [.year, .day, .type], [.project]]

    init(model: AppModel) {
        self.model = model
        let current = SetupAnswers(model.defaultProfile)
        before = current
        _answers = State(initialValue: current)
        // Suggested on first start, nothing is switched on before the last step.
        _login = State(initialValue: LoginItem.isOn || model.history.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Step \(step + 1) of \(Self.count)", "Schritt \(step + 1) von \(Self.count)")).foregroundStyle(.secondary)
                Text(title).font(.largeTitle.bold())
                Text(intro).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: 620, alignment: .leading).padding(.top, 44).padding(.horizontal, 24)
            Form { content }.formStyle(.grouped).scrollContentBackground(.hidden).frame(maxWidth: 660)
            Spacer(minLength: 0)
            Divider()
            HStack {
                if step > 0 { Button(L("Back", "Zurück")) { step -= 1 } }
                Spacer()
                if step < Self.count - 1 {
                    Button(L("Continue", "Weiter")) { step += 1 }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(step == 1 && answers.folder.isEmpty)
                } else {
                    Button(L("Get Started", "Loslegen")) { finish() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }.controlSize(.large).padding(16)
        }.frame(minWidth: 780, minHeight: 520)
    }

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
        case 2: L("You can change this later, for each profile and each run.", "Das kannst du später ändern, je Profil und je Vorgang.")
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
                point("sdcard", L("Knows your card", "Erkennt deine Karte"), L("Cameras, drones, 360° cameras and action cams each load their own profile.", "Kameras, Drohnen, 360°-Kameras und Actioncams laden jeweils ihr eigenes Profil."))
                point("checkmark.shield", L("Checks every copy", "Prüft jede Kopie"), L("Each copy is read back and compared. Existing files are never replaced.", "Jede Kopie wird zurückgelesen und verglichen. Vorhandene Dateien werden nie ersetzt."))
                point("sparkles.rectangle.stack", L("Tidies up", "Räumt auf"), L("Shows what is still missing elsewhere and deletes only what is saved.", "Zeigt, was anderswo noch fehlt, und löscht nur, was gesichert ist."))
            }
        case 1:
            Section { FolderField(title: L("Folder", "Zielordner"), path: $answers.folder) } footer: {
                Text(L("An external drive works too, as long as it is connected when you copy.", "Auch ein externes Laufwerk ist möglich, solange es beim Kopieren angeschlossen ist.")).foregroundStyle(.secondary)
            }
        case 2:
            Section {
                Picker(L("Folders", "Ordner"), selection: $answers.levels) {
                    ForEach(Self.layouts, id: \.self) { Text(example($0)).tag($0) }
                    if !Self.layouts.contains(before.levels) { Text(L("Keep my own: ", "Eigene behalten: ") + example(before.levels)).tag(before.levels) }
                }.pickerStyle(.radioGroup)
            }
            Section {
                Toggle(isOn: $model.settings.detectProfile) {
                    Text(L("Detect the device and load its profile", "Gerät erkennen und passendes Profil laden"))
                    Text(L("Drones and action cams also get a folder per camera model.", "Drohnen und Actioncams bekommen zusätzlich einen Ordner je Kameramodell."))
                }
            }
        case 3:
            Section {
                Toggle(isOn: $login) {
                    Text(L("Start at login", "Beim Anmelden starten"))
                    Text(L("Only the menu bar icon is visible until you insert a card.", "Bis du eine Karte einsteckst, siehst du nur das Symbol in der Menüleiste."))
                }
                Picker(L("New card", "Neue Karte"), selection: $model.settings.insertAction) {
                    Text(L("Small window below the menu bar icon", "Kleines Fenster unter dem Symbol")).tag(AppSettings.InsertAction.panel)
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
                    Text(L("Only files with a verified copy. This cannot be undone.", "Nur Dateien mit geprüfter Kopie. Das lässt sich nicht rückgängig machen."))
                }
                Toggle(L("Eject the card", "Karte auswerfen"), isOn: $answers.eject)
            } footer: {
                Text(L("You can switch both for every single run.", "Beides kannst du bei jedem Vorgang umschalten.")).foregroundStyle(.secondary)
            }
        default:
            Section {
                LabeledContent(L("Folder", "Zielordner"), value: shortPath(answers.folder))
                LabeledContent(L("Sorted by", "Sortierung"), value: example(answers.levels))
                LabeledContent(L("Start at login", "Beim Anmelden starten"), value: yes(login))
                LabeledContent(L("Delete originals", "Originale löschen"), value: yes(answers.delete))
            }
            if Updates.shared.isAvailable { Section { Toggle(L("Install updates automatically", "Updates automatisch installieren"), isOn: $autoInstall) } }
            if let loginError {
                Section {
                    Notice(text: loginError, icon: "exclamationmark.triangle.fill", color: .orange)
                    Button(L("Open Login Items Settings", "Einstellungen für Anmeldeobjekte öffnen")) { SMAppService.openSystemSettingsLoginItems() }
                    Text(L("Click “Get Started” to continue without it.", "Mit „Loslegen“ machst du ohne Autostart weiter.")).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        Label { Text(title).font(.headline); Text(text).foregroundStyle(.secondary) } icon: { Image(systemName: icon).foregroundStyle(.tint) }.padding(.vertical, 4)
    }

    private func yes(_ on: Bool) -> String { on ? L("Yes", "Ja") : L("No", "Nein") }

    private func example(_ levels: [FolderLevel]) -> String {
        levels.map {
            switch $0 {
            case .project: L("Project", "Projekt")
            case .year: "2026"
            case .month: "2026-12"
            case .day: "2026-12-25"
            case .type: L("Photos", "Fotos")
            case .device: L("Camera model", "Kameramodell")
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
        model.page = model.sessions.first(where: \.volume.isCard).map { .card($0.id) } ?? .profiles
    }
}
