import AppKit
import RawkiveCore
import SwiftUI

enum Links {
    static let source = URL(string: "https://github.com/TMO-Systems/Rawkive")!
    static let report = URL(string: "https://github.com/TMO-Systems/Rawkive/issues/new/choose")!
    static let license = URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!
}

extension AppModel {
    /// Versions and counts for a bug report. Never names or paths.
    var diagnostics: String {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
        var d = Diagnostics()
        d.version = info("CFBundleShortVersionString"); d.build = info("CFBundleVersion"); d.language = isGerman ? "German" : "English"
        d.settings = settings; d.history = history; d.templates = profiles.count
        d.configFile = sync.file != nil; d.updates = Updates.shared.isAvailable
        let path = Bundle.main.bundlePath
        d.home = path.contains("/AppTranslocation/") ? .temporary : path.hasPrefix("/Applications/") ? .applications : .other
        d.unread = sessions.filter { $0.mounted && $0.contents == nil }.map { s in
            if case .failed = s.phase { return (.failed, .init(s.volume.url)) }
            return (s.volume.isCard ? .reading : .notACard, .init(s.volume.url))
        }
        let drives = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsRootFileSystemKey], options: .skipHiddenVolumes) ?? []
        d.fixedDrives = drives.filter { (try? $0.resourceValues(forKeys: [.volumeIsRootFileSystemKey]))?.volumeIsRootFileSystem != true && Volume($0) == nil }.count
        d.blocked = sessions.compactMap { $0.obstacle.map(Diagnostics.code) }
        d.cards = sessions.compactMap { s in s.contents.map { ($0, s.job, s.mounted ? Diagnostics.Drive(s.volume.url) : nil, s.isBusy) } }
        return d.text
    }
}

/// Shows the whole report before it is copied, so nobody has to trust it blindly.
struct DiagnosticsView: View {
    let text: String
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageTitle(L("Diagnostics", "Diagnose"), size: 26)
            Text(L("This is everything. It holds no names of files, projects, cards or folders, and nothing is sent. Copy it and paste it into your report.", "Das ist alles. Es enthält keine Namen von Dateien, Projekten, Karten oder Ordnern, und es wird nichts verschickt. Kopiere es und füge es in deine Meldung ein."))
                .foregroundStyle(Theme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.frame(height: 260).background(Theme.bg, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line))
            HStack(spacing: 10) {
                Button(L("Close", "Schließen"), action: close).buttonStyle(SideButton(height: 40)).keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("Report on GitHub", "Auf GitHub melden")) { copy(); NSWorkspace.shared.open(Links.report) }.buttonStyle(SideButton(height: 40))
                    .help(L("Copies the report and opens the form in your browser", "Kopiert die Diagnose und öffnet das Formular im Browser"))
                Button(copied ? L("Copied", "Kopiert") : L("Copy", "Kopieren"), action: copy).buttonStyle(MainButton(height: 40)).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 640).background(Theme.panel).rawkiveLook()
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
}

struct HelpSection: View {
    @Environment(AppModel.self) private var model
    @State private var report: String?

    var body: some View {
        Section(L("Help", "Hilfe")) {
            LabeledContent {
                Button(L("Show Diagnostics…", "Diagnose zeigen …")) { report = model.diagnostics }
            } label: {
                Text(L("Something is wrong?", "Etwas klappt nicht?"))
                Hint(L("Versions and counts for a report, without names or paths. You see everything before you copy it.", "Versionen und Anzahlen für eine Meldung, ohne Namen und Pfade. Du siehst alles, bevor du es kopierst."))
            }.labeledContentStyle(ButtonRow())
            LabeledContent {
                Button(L("Source Code", "Quellcode")) { NSWorkspace.shared.open(Links.source) }
                Button(L("License", "Lizenz")) { NSWorkspace.shared.open(Links.license) }
            } label: {
                Text(L("Free software", "Freie Software"))
                Hint(L("Copyright © 2026 TMO Systems. GPL-3.0, without any warranty.", "Copyright © 2026 TMO Systems. GPL-3.0, ohne jede Gewährleistung."))
            }.labeledContentStyle(ButtonRow())
        }.sheet(isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) { DiagnosticsView(text: report ?? "") { report = nil } }
    }
}
