import AppKit
import RawkiveCore
import SwiftUI

extension Editor {
    var title: String {
        switch self {
        case .resolve: "DaVinci Resolve"
        case .lightroom: "Lightroom Classic"
        }
    }
    @MainActor var app: URL? { bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first }
    @MainActor var isRunning: Bool { bundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } }
}

/// The small plug-in that adds a project to the open Lightroom catalog.
enum LightroomPlugIn {
    static let address = URL(string: "lightroom://io.github.tmo-systems.rawkive.lightroom/import")!
    private static var support: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private static var target: URL { support.appendingPathComponent("Adobe/Lightroom/Modules/Rawkive.lrplugin") }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: target.path) }
    static func remove() throws { try FileManager.default.removeItem(at: target) }

    /// Returns true if it was missing or outdated. Lightroom finds it only when it starts.
    static func install() throws -> Bool {
        guard let source = Bundle.main.url(forResource: "Rawkive", withExtension: "lrplugin") else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        if fm.contentsEqual(atPath: source.path, andPath: target.path) { return false }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.copyItem(at: source, to: target)
        return true
    }

    /// - Returns: the file that the plug-in deletes once it has read it.
    static func add(_ job: String) throws -> URL {
        // The plug-in looks in this folder. It cannot know about a test folder.
        let folder = support.appendingPathComponent("Rawkive/Lightroom")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(UUID().uuidString + ".job")
        try Data(job.utf8).write(to: file, options: .atomic)
        return file
    }

    /// Asks Lightroom to look for new projects until it has taken this one. While it starts, it does not listen yet.
    /// - Parameter restart: it runs without the plug-in, so wait until it was closed and opened again.
    @MainActor static func deliver(_ job: URL, afterRestart restart: Bool) async {
        let quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        var closed = !restart
        for _ in 0..<(restart ? 600 : 60) {
            try? await Task.sleep(for: .seconds(2))
            guard FileManager.default.fileExists(atPath: job.path) else { return }
            if !Editor.lightroom.isRunning { closed = true } else if closed { _ = try? await NSWorkspace.shared.open(address, configuration: quiet) }
        }
    }
}

extension CardSession {
    /// Hands the whole project over, with the recordings of all cards so far.
    /// - Parameter plugIn: the user has agreed to the plug-in. Rawkive never adds anything to another app without asking.
    func prepare(_ editor: Editor, plugIn: Bool = false) async {
        guard !preparing else { return }
        asksForPlugIn = false
        guard let app = editor.app else { editorNote = L("\(editor.title) is not installed on this Mac.", "\(editor.title) ist auf diesem Mac nicht installiert."); return }
        if editor == .lightroom, !plugIn, !LightroomPlugIn.isInstalled { asksForPlugIn = true; editorNote = nil; return }
        preparing = true; editorNote = nil
        defer { preparing = false }
        let homes = homes.filter { FileManager.default.fileExists(atPath: $0.path) }, name = projectTitle, custom = model.settings.customExtensions
        guard let home = homes.first else { return }
        do {
            switch editor {
            case .resolve:
                // The free version cannot be controlled from outside. Its own import turns folders into bins, sound included.
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
                NSWorkspace.shared.activateFileViewerSelecting(homes)
                let name = home.lastPathComponent
                editorNote = L("In DaVinci Resolve, open or create a project. On the Cut page, click “Import Media Folder” at the top left and choose “\(name)”. All clips then lie in the same folders. After another card, right-click the folder there and choose “Resync Media Files”. If the card brought new folders, import the project folder once more.", "Öffne oder erstelle in DaVinci Resolve ein Projekt. Klicke auf der Seite „Cut“ oben links auf „Import Media Folder“ und wähle „\(name)“. Dann liegen alle Clips in denselben Ordnern. Nach einer weiteren Karte: Rechtsklick auf den Ordner, dann „Resync Media Files“. Sind dabei neue Ordner entstanden, importiere den Projektordner noch einmal.")
            case .lightroom:
                let project = await Task.detached { HandOff(name: name, homes: homes, custom: custom) }.value
                guard !project.items.isEmpty else { editorNote = L("The project holds no photos or videos.", "Im Projekt sind keine Fotos oder Videos."); return }
                let job = project.lightroomJob()
                let (new, file) = try await Task.detached { (try LightroomPlugIn.install(), try LightroomPlugIn.add(job)) }.value
                let restart = new && editor.isRunning
                if restart {
                    editorNote = L("Please quit and reopen Lightroom Classic once. The project then appears by itself.", "Bitte beende Lightroom Classic einmal und öffne es wieder. Das Projekt erscheint dann von selbst.")
                } else { _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init()) }
                Task { await LightroomPlugIn.deliver(file, afterRestart: restart) }
            }
        } catch { editorNote = error.localizedDescription }
    }
}

/// What came of handing the project over, or what is still needed for it.
struct EditorNote: View {
    let session: CardSession
    var height: CGFloat = 48
    var body: some View {
        if session.asksForPlugIn {
            VStack(alignment: .leading, spacing: 8) {
                Notice(text: L("To add photos to your catalog, Lightroom Classic needs a small plug-in from Rawkive. You can remove it in the settings at any time.", "Damit die Fotos in deinen Katalog kommen, braucht Lightroom Classic ein kleines Zusatzmodul von Rawkive. In den Einstellungen kannst du es jederzeit wieder entfernen."), icon: "puzzlepiece.extension.fill")
                Button(L("Add Plug-in", "Zusatzmodul hinzufügen")) { Task { await session.prepare(.lightroom, plugIn: true) } }.buttonStyle(SideButton(height: height))
            }
        } else if let n = session.editorNote { Notice(text: n, icon: "arrow.right.circle.fill") }
    }
}

/// Only visible while the plug-in is there.
struct PlugInSection: View {
    @State private var installed = LightroomPlugIn.isInstalled
    @State private var problem: String?
    var body: some View {
        if installed {
            Section {
                LabeledContent(L("Plug-in for Lightroom Classic", "Zusatzmodul für Lightroom Classic")) {
                    Button(L("Remove", "Entfernen")) { do { try LightroomPlugIn.remove(); installed = false } catch { problem = error.localizedDescription } }
                }
            } footer: { if let problem { Text(problem) } }
        }
    }
}

/// Which app gets the project after the import.
struct EditorField: View {
    @Binding var editor: Editor?
    var height: CGFloat = 38
    var body: some View {
        SelectField(text: editor?.title ?? L("No app", "Keiner App"), height: height) {
            Button(L("No app", "Keiner App")) { editor = nil }
            ForEach(Editor.allCases) { e in Button(e.title) { editor = e } }
        }.accessibilityLabel(L("Open the project in", "Projekt öffnen mit")).accessibilityValue(editor?.title ?? L("No app", "Keiner App"))
    }
}
