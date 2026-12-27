import AppKit
import RawkiveCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            Theme.line.frame(width: 1)
            VStack(spacing: 0) {
                if let e = model.storeError {
                    Notice(text: L("Settings could not be saved: \(e)", "Einstellungen konnten nicht gespeichert werden: \(e)"), icon: "exclamationmark.triangle.fill").padding(12)
                }
                if case .waiting(let risks) = model.sync.status {
                    ConfigQuestion(sync: model.sync, risks: risks).padding(.horizontal, 48).padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .leading).background(Theme.panel)
                }
                Group {
                    switch model.page {
                    case .home: HomeView()
                    case .card(let id):
                        if let s = model.sessions.first(where: { $0.id == id }) { CardView(session: s).id(id) } else { HomeView() }
                    case .profiles: TemplatesView()
                    case .history: HistoryView()
                    case .settings: SettingsView()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            }.animation(still ? nil : .easeInOut(duration: 0.25), value: model.page)
        }
        .frame(minWidth: 1000, minHeight: 680)
        .background(Theme.bg)
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Wordmark().padding(.leading, 12).padding(.bottom, 28)
            row("Import", Artwork.navImport, importing) { model.page = model.currentCard.map { .card($0.id) } ?? .home }
            // One card needs no list. Several cards and other drives do.
            if model.sessions.count > 1 || model.sessions.contains(where: { !$0.volume.isCard }) {
                ForEach(model.sessions) { card($0) }
                ImportAllButton().padding(.leading, 46).padding(.vertical, 4)
            }
            row(L("Templates", "Vorlagen"), Artwork.navTemplates, model.page == .profiles) { model.page = .profiles }
            Spacer()
            row(L("History", "Verlauf"), Artwork.navHistory, model.page == .history) { model.page = .history }
            row(L("Settings", "Einstellungen"), Artwork.navSettings, model.page == .settings) { model.page = .settings }
        }
        .padding(.horizontal, 16).padding(.bottom, 28).padding(.top, 44).frame(width: 216) // Room for the window buttons.
    }

    private var importing: Bool { if case .card = model.page { true } else { model.page == .home } }

    private func row(_ title: String, _ icon: SVGShape, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon.stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)).frame(width: 20, height: 20)
                Text(title).font(.lexend(15, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Theme.text : Theme.muted)
            .padding(.horizontal, 14).frame(height: 44)
            .background(on ? Theme.panel : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: on)
        }.buttonStyle(QuietButton()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func card(_ s: CardSession) -> some View {
        HStack(spacing: 8) {
            Button { model.page = .card(s.id) } label: {
                Text(s.label).font(.lexend(14)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .foregroundStyle(model.page == .card(s.id) ? Theme.text : Theme.muted).contentShape(Rectangle())
            }.buttonStyle(QuietButton())
            if s.result?.isComplete == true { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent).accessibilityLabel(L("Finished", "Fertig")) }
            if s.isBusy { Text("\(percent(s.progress.fraction)) %").font(.lexend(12)).foregroundStyle(Theme.accent) }
            else if s.mounted {
                Button { Task { await s.eject() } } label: { Image(systemName: "eject") }.buttonStyle(QuietButton()).accessibilityLabel(L("Eject \(s.volume.name)", "\(s.volume.name) auswerfen"))
            } else {
                Button { model.dismiss(s) } label: { Image(systemName: "xmark") }.buttonStyle(QuietButton()).accessibilityLabel(L("Close", "Schließen"))
            }
        }.padding(.leading, 46).padding(.trailing, 14)
    }
}

/// Shown as soon as two cards are waiting.
struct ImportAllButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let cards = model.waitingCards, delete = cards.contains { $0.job.deleteAfterCopy && !$0.volume.readOnly }
        if cards.count > 1, !model.importingAll {
            Button(delete ? L("Import All and Delete", "Alle importieren, löschen") : L("Import All", "Alle importieren")) { Task { await model.importAll() } }.buttonStyle(SideButton(height: 32))
                .help(delete ? L("Deletes the originals where the template says so, after checking the copies", "Löscht die Originale dort, wo es die Vorlage vorsieht, nach geprüfter Kopie") : L("Imports the cards one after the other", "Importiert die Karten nacheinander"))
        }
    }
}

/// History entries as rows, newest first.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var open: UUID?
    @State private var clearing = false

    var body: some View {
        Page {
            HStack {
                PageTitle(L("History", "Verlauf"))
                Spacer()
                Button(L("Clear", "Leeren")) { clearing = true }.buttonStyle(SideButton()).disabled(model.history.isEmpty)
                    .confirmationDialog(L("Clear the whole history?", "Den ganzen Verlauf leeren?"), isPresented: $clearing) {
                        Button(L("Clear", "Leeren"), role: .destructive) { model.clearHistory() }
                    } message: { Text(L("This cannot be undone. Rawkive still recognizes files it has copied.", "Das lässt sich nicht rückgängig machen. Bereits kopierte Dateien erkennt Rawkive weiterhin.")) }
            }
            if model.history.isEmpty {
                Text(L("No imports yet.", "Noch keine Importe.")).foregroundStyle(Theme.muted)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) { ForEach(model.history) { row($0) } }
            }
        }
    }

    private func row(_ e: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open = open == e.id ? nil : e.id } } label: {
                HStack(spacing: 14) {
                    FolderIcon(color: e.failures.isEmpty && !e.cancelled && e.kind == .copy ? Theme.accent : Theme.border)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.project.isEmpty ? e.card : e.project).font(.lexend(15, .medium)).foregroundStyle(Theme.text)
                        Text(summary(e)).font(.lexend(13)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(e.date.formatted(date: .abbreviated, time: .shortened)).font(.lexend(14)).foregroundStyle(Theme.muted)
                }.frame(minHeight: 64).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open == e.id {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(e.folders, id: \.self) { f in Button(shortPath(f)) { showFolder(URL(fileURLWithPath: f)) }.buttonStyle(QuietButton()) }
                    FailureRows(list: e.failures)
                }.font(.lexend(13)).padding(.leading, 36).padding(.bottom, 16)
            }
            Line()
        }
    }

    private func summary(_ e: HistoryEntry) -> String {
        var parts = [e.card]
        if e.kind == .copy { parts.append(L("\(e.copied) copied, \(e.alreadyThere) already there", "\(e.copied) kopiert, \(e.alreadyThere) schon da")) }
        if e.deleted > 0 { parts.append(L("\(e.deleted) deleted from card", "\(e.deleted) von der Karte gelöscht")) }
        parts.append(bytes(e.bytes))
        if e.cancelled { parts.append(L("stopped", "abgebrochen")) }
        if !e.failures.isEmpty { parts.append(e.failures.count == 1 ? L("1 problem", "1 Problem") : L("\(e.failures.count) problems", "\(e.failures.count) Probleme")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct FailureRows: View {
    let list: [FileFailure]
    var body: some View {
        ForEach(list.prefix(100), id: \.self) { f in
            HStack { Text(f.path).lineLimit(1).truncationMode(.middle); Spacer(); Text(localizedReason(f.reason) + (f.place.map { " (" + driveName($0) + ")" } ?? "")).foregroundStyle(Theme.muted) }.textSelection(.enabled)
        }
        if list.count > 100 { Text(L("and \(list.count - 100) more", "und \(list.count - 100) weitere")).foregroundStyle(Theme.muted) }
    }
}
