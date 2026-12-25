import AppKit
import RawkiveCore
import SwiftUI

/// The menu bar icon and the small window that drops down from it when a card is inserted.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: CardPanel?

    override init() {
        super.init()
        item.button?.image = NSImage(systemSymbolName: "sdcard", accessibilityDescription: "Rawkive")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let cards = AppModel.shared.sessions.filter { $0.volume.isCard && $0.mounted }
        for card in cards {
            menu.addItem(entry("\(card.volume.name): \(card.newFiles) \(L("new", "neu"))") { [weak self] in self?.show(card) })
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

    func show(_ session: CardSession) {
        hide()
        // The window never changes its size. Only the card drawn inside it does, the rest is transparent.
        // Letting SwiftUI resize the window sends AppKit into an endless layout loop.
        let content = CardPanelView(session: session) { [weak self] in self?.hide() }
            .environment(AppModel.shared)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .padding(Self.margin)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = NSRect(origin: .zero, size: Self.size)
        let p = CardPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        p.makeKey()
    }

    func hide() { panel?.close(); panel = nil }

    private static let margin: CGFloat = 20
    private static let size = NSSize(width: 360 + 2 * margin, height: 560)

    private func place(_ p: NSPanel) {
        let icon = item.button?.window?.frame
        let screen = item.button?.window?.screen ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let size = Self.size, margin = Self.margin
        // The icon can be hidden behind the notch or by a full menu bar. Then use the top right corner.
        let wanted = icon.map { $0.midX - size.width / 2 } ?? .infinity
        let x = min(max(wanted, area.minX - margin + 8), area.maxX - size.width + margin - 8)
        p.setFrameOrigin(NSPoint(x: x, y: area.maxY - size.height + margin - 6))
    }
}

/// Accepts typing without bringing the whole app to the front.
final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

struct CardPanelView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    let close: () -> Void

    private var deletes: Bool { session.job.deleteAfterCopy && !session.volume.readOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(session.volume.name, systemImage: "sdcard").font(.headline).lineLimit(1)
                Spacer()
                if session.mounted, !session.isBusy {
                    Button { Task { await session.eject() } } label: { Image(systemName: "eject") }.accessibilityLabel(L("Eject", "Auswerfen"))
                }
                Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel(L("Close", "Schließen"))
            }.buttonStyle(.borderless)
            content
        }
        .padding(16).frame(width: 360).fixedSize(horizontal: false, vertical: true)
        .onChange(of: session.mounted) { _, mounted in if !mounted, session.result == nil { close() } }
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .scanning: ProgressView(L("Reading card…", "Karte wird gelesen …")).controlSize(.small)
        case .failed(let e): Notice(text: e, icon: "exclamationmark.triangle.fill", color: .orange)
        case .deleting: ProgressView(L("Deleting verified originals…", "Geprüfte Originale werden gelöscht …")).controlSize(.small)
        case .copying, .comparing:
            ProgressView(value: session.progress.fraction) {
                Text(session.phase == .copying ? L("Copying and verifying", "Kopieren und prüfen") : L("Comparing contents", "Inhalte vergleichen"))
            } currentValueLabel: {
                Text(L("\(session.progress.doneFiles) of \(session.progress.totalFiles) files", "\(session.progress.doneFiles) von \(session.progress.totalFiles) Dateien")).monospacedDigit()
            }
            HStack { Spacer(); Button(L("Stop", "Abbrechen")) { session.stop() } }
        case .ready:
            if let m = session.message { Notice(text: m, icon: "exclamationmark.triangle.fill", color: .orange) }
            if let r = session.result { result(r) } else { setup }
        }
    }

    @ViewBuilder private var setup: some View {
        if let c = session.contents {
            VStack(alignment: .leading, spacing: 2) {
                Text([c.device.title, c.model].compactMap { $0 }.joined(separator: " · "))
                Text(L("\(session.newFiles) new of \(c.files.count) files, \(bytes(session.newBytes))", "\(session.newFiles) neu von \(c.files.count) Dateien, \(bytes(session.newBytes))")).foregroundStyle(.secondary)
            }
            Picker(L("Profile", "Profil"), selection: Binding(get: { session.job.id }, set: { id in if let p = model.profiles.first(where: { $0.id == id }) { session.use(p) } })) {
                ForEach(model.profiles) { Text($0.name).tag($0.id) }
            }
            ProjectField(session: session)
            let preview = session.preview
            if let p = preview.problem { Notice(text: p, icon: "exclamationmark.triangle.fill", color: .orange) }
            else if session.nothingToDo { NothingNew() }
            else if !session.job.basePath.isEmpty { Text(L("To ", "Nach ") + shortPath(session.job.basePath)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            Toggle(L("Delete originals afterwards", "Originale danach löschen"), isOn: $session.job.deleteAfterCopy).disabled(session.volume.readOnly)
            HStack {
                Button(L("More…", "Mehr …")) { openMain() }
                Spacer()
                Button(deletes ? L("Copy and Delete", "Kopieren und löschen") : L("Copy", "Kopieren")) { Task { await session.copy() } }
                    .buttonStyle(.borderedProminent).tint(deletes ? .red : nil).keyboardShortcut(.defaultAction)
                    .disabled(preview.problem != nil || preview.paths.isEmpty || session.nothingToDo)
            }
        }
    }

    @ViewBuilder private func result(_ r: CopyResult) -> some View {
        if r.isComplete {
            Notice(text: L("\(r.copied) files copied and verified, \(r.alreadyThere) were already there.", "\(r.copied) Dateien kopiert und geprüft, \(r.alreadyThere) waren schon da."), icon: "checkmark.circle.fill", color: .green)
        } else {
            Notice(text: r.cancelled ? L("Stopped. \(r.copied) files are copied and verified.", "Abgebrochen. \(r.copied) Dateien sind kopiert und geprüft.")
                   : L("\(r.failures.count) files could not be copied. Nothing was deleted.", "\(r.failures.count) Dateien konnten nicht kopiert werden. Es wurde nichts gelöscht."), icon: "exclamationmark.triangle.fill", color: .orange)
        }
        if let d = session.deletion { Notice(text: L("\(d.deleted) originals deleted, \(d.kept.count) kept.", "\(d.deleted) Originale gelöscht, \(d.kept.count) behalten."), icon: "trash") }
        if !session.mounted { Notice(text: L("The card has been ejected.", "Die Karte ist ausgeworfen."), icon: "eject.fill") }
        HStack {
            Button(L("Details", "Details")) { openMain() }
            Spacer()
            if let folder = r.folders.sorted().first { Button(L("Show in Finder", "Im Finder zeigen")) { NSWorkspace.shared.open(URL(fileURLWithPath: folder)); close() }.buttonStyle(.borderedProminent) }
        }
    }

    private func openMain() { model.page = .card(session.id); model.showWindow() }
}
