import AppKit
import RawkiveCore
import SwiftUI

/// The menu bar icon and the small window that drops down from it when a card is inserted.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: CardPanel?
    private var shown: PanelCard?

    override init() {
        super.init()
        item.button?.image = Artwork.menuBarIcon
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        follow()
    }

    // MARK: Visibility

    /// A hidden icon comes back while a card is being worked on, so nobody pulls it out too early.
    private func follow() {
        let model = AppModel.shared
        let (wanted, busy) = withObservationTracking { (model.mac.menuBarIcon, model.isBusy) } onChange: { [weak self] in
            // The new value is there only after this call.
            Task { @MainActor in self?.follow() }
        }
        if wanted || busy { item.isVisible = true; worked = busy; return }
        guard worked else { item.isVisible = false; return }
        // Short imports would only make it flicker.
        worked = false
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !model.mac.menuBarIcon, !model.isBusy { self?.item.isVisible = false }
        }
    }
    private var worked = false

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let cards = AppModel.shared.sessions.filter { $0.volume.isCard && $0.mounted }
        for card in cards {
            menu.addItem(entry("\(card.volume.name): \(card.newFiles) \(L("new", "neu"))") { [weak self] in self?.show(card, focus: true) })
        }
        if cards.isEmpty {
            let none = NSMenuItem(title: L("No card inserted", "Keine Karte eingesteckt"), action: nil, keyEquivalent: "")
            menu.addItem(none)
        }
        menu.addItem(.separator())
        menu.addItem(entry(L("Open Rawkive", "Rawkive öffnen")) { AppModel.shared.showWindow() })
        menu.addItem(entry(L("Settings…", "Einstellungen …")) { AppModel.shared.page = .settings; AppModel.shared.showWindow() })
        if Updates.shared.isAvailable { menu.addItem(entry(L("Check for Updates…", "Nach Updates suchen …")) { Updates.shared.check() }) }
        menu.addItem(.separator())
        menu.addItem(entry(L("Quit Rawkive", "Rawkive beenden")) { NSApp.terminate(nil) })
    }

    private func entry(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = Action(action)
        return item
    }
    @objc private func run(_ sender: NSMenuItem) { (sender.representedObject as? Action)?.run() }
    private final class Action { let run: () -> Void; init(_ run: @escaping () -> Void) { self.run = run } }

    // MARK: Small window

    /// - Parameter focus: takes the keyboard. Not when a card is inserted, because the user may be typing somewhere else.
    func show(_ session: CardSession, focus: Bool = false) {
        if let shown, panel?.isVisible == true, shown.session !== session {
            // A running import stays in view. The new card appears in the list above it.
            if focus || !shown.session.isBusy { shown.session = session }
            if focus { panel?.makeKey() }
            return
        }
        hide()
        let size = windowSize, card = PanelCard(session)
        shown = card
        // The window never changes its size. Only the card drawn inside it does, the rest is transparent.
        // Letting SwiftUI resize the window sends AppKit into an endless layout loop.
        let content = CardPanelStack(card: card, room: Self.room(size)) { [weak self] in self?.hide() }
            .environment(AppModel.shared)
            .rawkiveLook()
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .padding(Self.margin)
            .frame(width: size.width, height: size.height, alignment: .top)
        let host = PanelHost(rootView: content)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = NSRect(origin: .zero, size: size)
        let p = CardPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.appearance = NSAppearance(named: .darkAqua)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Inside a plain view, SwiftUI has no say in the constraints of the window.
        let container = NSView(frame: host.frame)
        container.addSubview(host)
        p.contentView = container
        panel = p
        place(p)
        p.orderFrontRegardless()
        if focus { p.makeKey() }
    }

    func hide() { panel?.close(); panel = nil; shown = nil }

    private static let margin: CGFloat = 20
    static let width: CGFloat = 420
    /// As tall as the screen allows, because the card inside can be opened to show all settings.
    private var windowSize: NSSize {
        let area = (item.button?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        return NSSize(width: Self.width + 2 * Self.margin, height: min(area, 860))
    }
    /// What is left for the settings below everything else.
    private static func room(_ size: NSSize) -> CGFloat { max(160, size.height - 2 * margin - 670) }

    private func place(_ p: NSPanel) {
        let icon = item.isVisible ? item.button?.window?.frame : nil
        let screen = item.button?.window?.screen ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let size = p.frame.size, margin = Self.margin
        // The icon can be switched off, hidden behind the notch or by a full menu bar. Then use the top right corner.
        let wanted = icon.map { $0.midX - size.width / 2 } ?? .infinity
        let x = min(max(wanted, area.minX - margin + 8), area.maxX - size.width + margin - 8)
        p.setFrameOrigin(NSPoint(x: x, y: area.maxY - size.height + margin - 6))
    }
}

/// Buttons work with the first click, although the window does not have the keyboard yet.
final class PanelHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Accepts typing without bringing the whole app to the front.
final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

/// The card that the small window shows.
@MainActor @Observable
final class PanelCard {
    var session: CardSession
    init(_ session: CardSession) { self.session = session }
}

/// With several cards, a list on top shows how far each one is.
struct CardPanelStack: View {
    @Environment(AppModel.self) private var model
    @Bindable var card: PanelCard
    var room: CGFloat = 340
    let close: () -> Void

    private var cards: [CardSession] { model.sessions.filter { $0.volume.isCard && ($0.mounted || $0 === card.session || $0.result?.isComplete == false) } }
    private var finished: Int { model.sessions.filter(\.volume.isCard).count - cards.count }
    private var decision: Bool { if case .waiting = model.sync.status { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            if decision {
                HStack(spacing: 8) {
                    Text(L("Shared templates: decision needed", "Gemeinsame Vorlagen: Entscheidung nötig")).font(.lexend(13))
                    Spacer(minLength: 0)
                    Button(L("Show", "Zeigen")) { model.showWindow() }.buttonStyle(SideButton(height: 30))
                }.padding(.horizontal, 18).padding(.vertical, 10)
                Line()
            }
            if cards.count > 1 || finished > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(shown) { row($0) }
                    if finished > 0 { Text(finished == 1 ? L("1 card finished", "1 Karte fertig") : L("\(finished) cards finished", "\(finished) Karten fertig")).font(.lexend(13)).foregroundStyle(Theme.muted).padding(.horizontal, 10).frame(height: 26) }
                    ImportAllButton().padding(.top, 8)
                }.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10).frame(width: MenuBar.width, alignment: .leading)
                Line()
            }
            CardPanelView(session: card.session, room: max(120, room - (cards.count > 1 || finished > 0 ? CGFloat(shown.count) * 34 + 60 : 0)), close: close) {
                if let next = cards.first(where: { $0.mounted && $0 !== card.session }) { card.session = next } else { close() }
            }.id(card.session.id)
        }
        // The question about a missing name has to be visible.
        .onChange(of: cards.first(where: \.askingForName)?.id) { _, id in if let asking = cards.first(where: { $0.id == id }) { card.session = asking } }
    }

    /// At most six, and always the one below.
    private var shown: [CardSession] {
        let first = Array(cards.prefix(6))
        return first.contains { $0 === card.session } ? first : first.dropLast() + [card.session]
    }

    private func row(_ s: CardSession) -> some View {
        Button { card.session = s } label: {
            HStack(spacing: 10) {
                Text(s.label).font(.lexend(14, .medium)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 8)
                CardState(session: s)
            }.padding(.horizontal, 10).frame(height: 32).background(s === card.session ? Theme.panel : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(s === card.session ? .isSelected : [])
    }
}

/// A view of its own, so the progress of one card does not draw the settings of another one again.
private struct CardState: View {
    let session: CardSession
    var body: some View { Text(text(session)).font(.lexend(13)).foregroundStyle(session.isBusy ? Theme.accent : Theme.muted).lineLimit(1) }

    private func text(_ s: CardSession) -> String {
        if let r = s.result { return r.isComplete ? L("finished", "fertig") : L("not complete", "unvollständig") }
        if s.isBusy { return "\(percent(s.progress.fraction)) %" }
        if s.phase == .scanning || s.checking { return L("reading…", "wird gelesen …") }
        return s.newFiles == 0 ? L("nothing new", "nichts Neues") : L("\(s.newFiles) new", "\(s.newFiles) neu")
    }
}

struct CardPanelView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    var room: CGFloat = 340
    let close: () -> Void
    /// The card was pulled out.
    var gone: () -> Void = {}

    private var deletes: Bool { session.deletes }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Mark(folder: folder, width: 30).id(session.result == nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.lexend(17, .semibold)).lineLimit(1).contentTransition(.opacity)
                    Text(subtitle).font(.lexend(13)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if session.mounted, !session.isBusy {
                    if session.result == nil { Button { Task { await session.scan(first: false) } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(L("Read again", "Neu einlesen")).help(L("Read again", "Neu einlesen")) }
                    Button { Task { await session.eject() } } label: { Image(systemName: "eject") }.accessibilityLabel(L("Eject", "Auswerfen"))
                }
                Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel(L("Close", "Schließen"))
            }.buttonStyle(QuietButton())
            content
        }
        .padding(18).frame(width: MenuBar.width).fixedSize(horizontal: false, vertical: true)
        .animation(.easeInOut(duration: 0.25), value: session.phase)
        .onChange(of: session.mounted) { _, mounted in if !mounted, session.result == nil { gone() } }
    }

    private var folder: Mark.Folder {
        if let r = session.result { return r.isComplete ? .done : .filling(session.progress.fraction) }
        return session.phase == .copying || session.phase == .comparing ? .filling(session.progress.fraction) : .waiting
    }

    private var title: String {
        if let r = session.result { return session.resultTitle(r) }
        switch session.phase {
        case .copying: return session.paused ? L("Import paused", "Import pausiert") : L("Importing", "Import läuft")
        case .comparing: return L("Comparing contents", "Inhalte werden verglichen")
        default: return session.phase == .ready && session.nothingToDo ? L("Already saved", "Schon gesichert") : session.volume.name
        }
    }

    private var subtitle: String {
        if session.result != nil || session.isBusy { return session.projectTitle }
        guard let c = session.contents else { return L("Reading card…", "Karte wird gelesen …") }
        if session.checking { return L("Checking what is already there…", "Es wird geprüft, was schon da ist …") }
        return [c.device == .unknown ? nil : c.device.title, L("\(session.newFiles) new", "\(session.newFiles) neu"), bytes(session.newBytes)].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var content: some View {
        if let r = session.result { result(r) }
        else {
            switch session.phase {
            case .scanning: EmptyView()
            case .failed(let e):
                Notice(text: e, icon: "exclamationmark.triangle.fill")
                if session.volume.blocked { PrivacyButton(height: 36) }
            case .deleting: Text(L("Deleting verified originals…", "Geprüfte Originale werden gelöscht …")).font(.lexend(14)).foregroundStyle(Theme.muted)
            case .copying, .comparing: working
            case .ready:
                if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill") }
                setup
            }
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(percent(session.progress.fraction)) %").font(.lexend(34, .semibold)).tracking(-1)
                Spacer(minLength: 0)
                Text(L("\(session.progress.doneFiles) of \(session.progress.totalFiles) files", "\(session.progress.doneFiles) von \(session.progress.totalFiles) Dateien")).font(.lexend(13)).foregroundStyle(Theme.muted)
            }
            Bar(fraction: session.progress.fraction)
            if let t = session.roundTitle { Text(t).font(.lexend(13)).foregroundStyle(Theme.muted).lineLimit(1) }
            if let note = session.safeNote { Notice(text: note, icon: "checkmark.circle.fill") }
            if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill") }
            HStack(spacing: 8) {
                if session.cardFree { ReleaseButton(session: session) }
                Spacer()
                Button(L("Cancel", "Abbrechen")) { session.stop() }.buttonStyle(SideButton(height: 36))
                if session.phase == .copying { Button(session.paused ? L("Resume", "Fortsetzen") : L("Pause", "Pausieren")) { session.togglePause() }.buttonStyle(MainButton(height: 36)) }
            }
        }
    }

    @ViewBuilder private var setup: some View {
        if session.contents != nil {
            let preview = session.preview
            // The question about protected originals takes its room from here.
            Fitting(limit: room + (session.askingAboutProtected ? 270 : 480)) {
                VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 8) {
                if session.hasProject { ProjectBlock(title: "", text: $session.project, existing: $session.existingProject, profile: session.job, height: 38, missing: session.askingForName); NameNote(session: session) }
                SelectField(text: session.job.name, height: 38) { ForEach(model.profiles) { p in Button(p.name) { session.use(p) } } }.accessibilityLabel(L("Template", "Vorlage")).accessibilityValue(session.job.name)
            }
            UnreadableNote(session: session)
            VStack(alignment: .leading, spacing: 7) {
                Text(L("What to import?", "Was importieren?")).font(.lexend(13, .medium))
                ChoiceField(session: session, small: true)
            }
            if session.leftBehind > 0, session.missingInCard == 0 { Text(session.isPart ? L("Not selected: \(files(session.leftBehind))", "Nicht ausgewählt: \(files(session.leftBehind))") : L("Not part of this template: \(files(session.leftBehind))", "Nicht in dieser Vorlage: \(files(session.leftBehind))")).font(.lexend(13)).foregroundStyle(Theme.accent) }
            RunEditor(session: session, small: true, room: room)
            if let p = preview.problem { Notice(text: p, icon: "exclamationmark.triangle.fill") }
            else { KnownNote(session: session) }
            Toggle(L("Delete originals afterwards", "Originale danach löschen"), isOn: $session.job.deleteAfterCopy).font(.lexend(14)).disabled(session.volume.readOnly)
                    if session.job.deleteAfterCopy, !session.volume.readOnly { DeleteHint(session: session) }
            if session.asksAboutCloud { CloudToggle(session: session).font(.lexend(14)) }
            if session.asksForProtected { ProtectedToggles(profile: $session.job).font(.lexend(14)) }
            Toggle(L("Eject the card afterwards", "Karte danach auswerfen"), isOn: $session.job.ejectAfterCopy).font(.lexend(14))
                }
            }
            // Outside of the scrolling part, so nobody can miss it.
            ProtectedWarning(session: session)
            HStack(spacing: 8) {
                Button(L("Large window", "Großes Fenster")) { openMain() }.buttonStyle(SideButton(height: 36))
                Spacer()
                if session.nothingToDo { Button(L("Eject", "Auswerfen")) { Task { await session.eject() } }.buttonStyle(MainButton(height: 36)) }
                else { Button(deletes ? L("Import and Delete", "Importieren und löschen") : L("Import", "Importieren")) { Task { await session.start() } }
                    .buttonStyle(MainButton(height: 36)).keyboardShortcut(deletes ? nil : .defaultAction)
                    .disabled(preview.problem != nil || preview.paths.isEmpty || session.nothingToDo || session.askingAboutProtected)
                }
            }
        }
    }

    @ViewBuilder private func result(_ r: CopyResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill") }
            Text(session.job.verifyCopies || session.deletion != nil ? L("Copied and verified: \(files(r.copied)). Already there: \(r.alreadyThere).", "Kopiert und geprüft: \(files(r.copied)). Schon da: \(r.alreadyThere).") : L("Copied: \(files(r.copied)). Already there: \(r.alreadyThere).", "Kopiert: \(files(r.copied)). Schon da: \(r.alreadyThere)."))
            if r.isComplete { LeftBehindNote(session: session) }
            if !r.unreadable.isEmpty { UnreadableNote(session: session) }
            ForEach(session.backupStates(r), id: \.id) { Text($0.name + ": " + $0.state).lineLimit(2).truncationMode(.middle) }
            AfterNotes(session: session, result: r)
            if r.mainFailures > 0 { Text(L("Not copied: \(files(r.mainFailures)). Nothing was deleted.", "Nicht kopiert: \(files(r.mainFailures)). Es wurde nichts gelöscht.")) }
            if let d = session.deletion { Text(L("Originals deleted: \(d.deleted), kept: \(d.kept.count).", "Originale gelöscht: \(d.deleted), behalten: \(d.kept.count).")) }
            Text(session.cardNote(r))
        }.font(.lexend(14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            Button(L("Details", "Details")) { openMain() }.buttonStyle(SideButton(height: 36))
            Spacer()
            if !r.isComplete, session.mounted { Button(L("Import the Rest", "Rest importieren")) { Task { await session.importRest() } }.buttonStyle(MainButton(height: 36)) }
            else if !r.folders.isEmpty {
                Button(session.homes.count > 1 ? L("Open Folders", "Ordner öffnen") : L("Open Folder", "Ordner öffnen")) { session.openFolders(); close() }.buttonStyle(MainButton(height: 36))
            }
        }
    }

    private func openMain() { model.page = .card(session.id); model.showWindow() }
}

/// As tall as its content, up to a limit. Then it scrolls.
struct Fitting<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0
    var body: some View {
        ScrollView { content.background(GeometryReader { g in Color.clear.onChange(of: g.size.height, initial: true) { height = g.size.height } }) }
            .scrollBounceBehavior(.basedOnSize).frame(height: height == 0 ? nil : min(height, limit))
    }
}
