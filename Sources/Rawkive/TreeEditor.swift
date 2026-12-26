import AppKit
import RawkiveCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: Dragging

/// What is being dragged inside the app. The data on the pasteboard only marks it as ours.
@MainActor @Observable
final class Drag {
    enum Item: Equatable {
        case folder(UUID)
        /// A new folder. Nil has a plain name.
        case level(FolderToken?)
        /// A placeholder, and its position if it is already part of a name.
        case token(String, from: Int?)
    }
    static let shared = Drag()
    static let type = UTType(exportedAs: "io.github.tmo-systems.rawkive.item")

    /// Things can only be dropped where they came from.
    private(set) var owner: UUID?
    private(set) var item: Item?
    var spot: AnyHashable?

    func start(_ item: Item, _ owner: UUID) -> NSItemProvider {
        self.item = item; self.owner = owner; spot = nil
        let p = NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: Self.type.identifier, visibility: .ownProcess) { $0(Data(), nil); return nil }
        return p
    }
    func end() { item = nil; owner = nil; spot = nil }
}

private struct DropArea: DropDelegate {
    let owner: UUID
    /// The place below the pointer. Nil refuses the item.
    let spot: (Drag.Item, CGPoint) -> AnyHashable?
    let drop: (Drag.Item, CGPoint) -> Void

    private func current(_ info: DropInfo) -> (Drag.Item, AnyHashable)? {
        guard Drag.shared.owner == owner, let item = Drag.shared.item, let s = spot(item, info.location) else { return nil }
        return (item, s)
    }
    func validateDrop(info: DropInfo) -> Bool { current(info) != nil }
    func dropEntered(info: DropInfo) { Drag.shared.spot = current(info)?.1 }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let now = current(info)?.1
        if Drag.shared.spot != now { Drag.shared.spot = now }
        return DropProposal(operation: now == nil ? .forbidden : .move)
    }
    func dropExited(info: DropInfo) { Drag.shared.spot = nil }
    func performDrop(info: DropInfo) -> Bool {
        guard let (item, _) = current(info) else { return false }
        withAnimation(.easeOut(duration: 0.2)) { drop(item, info.location) }
        Drag.shared.end()
        return true
    }
}

extension FolderToken {
    var title: String {
        switch self {
        case .project: L("Project", "Projekt")
        case .date: L("Import date", "Importdatum")
        case .year: L("Year", "Jahr")
        case .month: L("Month", "Monat")
        case .day: L("Day", "Tag")
        case .camera: L("Camera", "Kamera")
        case .counter: L("Counter", "Zähler")
        }
    }
    /// Capital letters in brackets always stand for something that is filled in later.
    var sign: String { "[" + (self == .project ? L("Project name", "Projektname") : title).uppercased() + "]" }
    static func sign(_ key: String) -> String {
        guard let t = FolderToken(key) else { return key }
        return t == .counter ? t.sign.dropLast() + " " + start(key) + "]" : t.sign
    }
    var help: String {
        switch self {
        case .project: L("The name you enter for the import", "Der Name, den du beim Import eingibst")
        case .date: L("The day of the import, e.g. 2026-12-26", "Der Tag des Imports, z. B. 2026-12-26")
        case .year: L("Year of the recording, e.g. 2026", "Jahr der Aufnahme, z. B. 2026")
        case .month: L("Month of the recording, e.g. 2026-12", "Monat der Aufnahme, z. B. 2026-12")
        case .day: L("Day of the recording, e.g. 2026-12-26", "Tag der Aufnahme, z. B. 2026-12-26")
        case .camera: L("Camera model", "Kameramodell")
        case .counter: L("Counts up: takes the highest number in the folder and continues", "Zählt hoch: nimmt die höchste Nummer im Ordner und macht weiter")
        }
    }
}

extension NameTemplate {
    /// The name with its placeholders in brackets, such as "[PROJECT NAME]_[YEAR]".
    var signs: String { tokens.enumerated().reduce(texts[0]) { $0 + FolderToken.sign($1.element) + texts[$1.offset + 1] } }
}

// MARK: Names

struct Placeholder: Identifiable {
    let id: String
    let title: String
    var help = ""
}

/// A name made of free text and placeholders. Both can be mixed in any order.
struct NameEditor: View {
    @Binding var text: String
    let all: [Placeholder]
    let label: String
    var small = false
    /// Shared with the tree around it, so its placeholders can be dropped here too.
    var owner: UUID?
    @State private var own = UUID()

    private var id: UUID { owner ?? own }
    private var height: CGFloat { small ? 28 : 32 }
    private var name: NameTemplate { NameTemplate(text, known: Set(all.map { String($0.id.prefix { $0 != ":" }) })) }
    private func edit(_ change: (inout NameTemplate) -> Void) { var n = name; change(&n); text = n.string }

    var body: some View {
        let name = name
        VStack(alignment: .leading, spacing: 8) {
            Flow(gap: 3) {
                ForEach(0..<(name.tokens.count * 2 + 1), id: \.self) { i in
                    if i % 2 == 0 { slot(i / 2, name) } else { token(i / 2, name.tokens[i / 2]) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.borderInput)).contentShape(Rectangle())
            // The free space belongs to the end of the name.
            .onDrop(of: [Drag.type], delegate: area(name.tokens.count))
            Flow(gap: 6) {
                ForEach(all) { p in
                    Text(p.title).font(.lexend(11, .medium)).foregroundStyle(Theme.muted).padding(.horizontal, 9).frame(height: 26)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))).contentShape(Rectangle())
                        .onClick { withAnimation(.easeOut(duration: 0.15)) { edit { $0.insert(p.id, at: $0.texts.count - 1) } } }
                        .onDrag { Drag.shared.start(.token(p.id, from: nil), id) }
                        .help(p.help).accessibilityElement().accessibilityLabel(L("Add \(p.title) to the name", "\(p.title) in den Namen einfügen")).accessibilityAddTraits(.isButton)
                }
            }
        }
    }

    private func slot(_ i: Int, _ name: NameTemplate) -> some View {
        let last = i == name.tokens.count, value = name.texts[i]
        let lit = Drag.shared.spot == AnyHashable(Slot(owner: id, index: i))
        return Text(value.isEmpty ? " " : value).font(.lexend(small ? 13 : 14)).lineLimit(1).opacity(0)
            .padding(.trailing, 3).frame(minWidth: last ? (name.tokens.isEmpty ? 220 : 60) : 12, minHeight: height, alignment: .leading)
            .overlay {
                TextField("", text: Binding(get: { self.name.texts.indices.contains(i) ? self.name.texts[i] : "" }, set: { new in edit { if $0.texts.indices.contains(i) { $0.texts[i] = new } } }))
                    .textFieldStyle(.plain).font(.lexend(small ? 13 : 14)).foregroundStyle(Theme.text)
                    .accessibilityLabel(name.tokens.isEmpty ? label : L("\(label), text \(i + 1)", "\(label), Text \(i + 1)"))
            }
            .background(lit ? Theme.accent.opacity(0.35) : i > 0 && !last ? Theme.panel : .clear, in: RoundedRectangle(cornerRadius: 4))
            .onDrop(of: [Drag.type], delegate: area(i))
    }

    private func token(_ i: Int, _ key: String) -> some View {
        let counter = FolderToken(key) == .counter && key.contains(":")
        let title = counter ? FolderToken.counter.sign : all.first { $0.id == key }?.title ?? key
        return HStack(spacing: 5) {
            if counter {
                Text(String(title.dropLast())).font(.lexend(small ? 11 : 12, .medium))
                // The first number also sets how many digits there are.
                TextField("", text: Binding(get: { String(self.name.tokens.indices.contains(i) ? self.name.tokens[i].drop { $0 != ":" }.dropFirst() : "") }, set: { new in
                    let digits = String(new.filter { ("0"..."9").contains($0) }.prefix(6))
                    edit { if $0.tokens.indices.contains(i) { $0.tokens[i] = "counter:" + digits } }
                })).textFieldStyle(.plain).multilineTextAlignment(.center).font(.lexend(small ? 12 : 13, .semibold)).frame(width: 50, height: height - 10)
                    .background(Theme.bg.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityLabel(L("First number", "Erste Nummer")).help(L("First number. 001 continues with 002, 1 continues with 2.", "Erste Nummer. Nach 001 kommt 002, nach 1 kommt 2."))
                Text("]").font(.lexend(small ? 11 : 12, .medium))
            } else { Text(title).font(.lexend(small ? 11 : 12, .medium)) }
            Button { withAnimation(.easeOut(duration: 0.15)) { edit { $0.remove(at: i) } } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).opacity(0.55).frame(width: 12, height: height).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel(L("Remove \(title)", "\(title) entfernen"))
        }
        .foregroundStyle(Theme.bg).padding(.leading, 9).padding(.trailing, 6).frame(height: height - 2).background(.white, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        .onDrag { Drag.shared.start(.token(key, from: i), id) }
        .onDrop(of: [Drag.type], delegate: area(i))
        .contextMenu {
            Button(L("Move Left", "Nach links")) { edit { $0.move(at: i, by: -1) } }.disabled(i == 0)
            Button(L("Move Right", "Nach rechts")) { edit { $0.move(at: i, by: 1) } }.disabled(i == name.tokens.count - 1)
            Button(L("Remove", "Entfernen")) { edit { $0.remove(at: i) } }
        }
        .help(L("Drag to change the order", "Ziehen, um die Reihenfolge zu ändern"))
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: L("Move left", "Nach links")) { edit { $0.move(at: i, by: -1) } }
        .accessibilityAction(named: L("Move right", "Nach rechts")) { edit { $0.move(at: i, by: 1) } }
    }

    private struct Slot: Hashable { let owner: UUID; let index: Int }

    private func area(_ i: Int) -> DropArea {
        DropArea(owner: id) { item, _ in
            switch item {
            case .token, .level(.some): AnyHashable(Slot(owner: id, index: i))
            default: nil
            }
        } drop: { item, _ in
            switch item {
            case .token(let key, let from):
                guard let from else { edit { $0.insert(key, at: i) }; return }
                if from == i || from == i - 1 { return }
                edit { n in
                    // Neighbours change places and keep the text between them.
                    if from == i + 1 { n.move(at: from, by: -1) } else { n.remove(at: from); n.insert(key, at: from < i ? i - 1 : i) }
                }
            case .level(let t?): edit { $0.insert(t.key, at: i) }
            default: break
            }
        }
    }
}

// MARK: Tree

/// The folders as they will be on disk. Everything can be renamed, moved and filled right here.
struct TreeEditor: View {
    @Binding var place: Place
    /// The main folder at the top.
    let root: AnyView
    let sample: Sample
    let profile: Profile
    /// Types with a tab of their own.
    var elsewhere: Set<MediaCategory> = []
    var small = false
    @State private var id = UUID()
    @State var open: UUID?

    private struct Row: Identifiable {
        var id: UUID { node.id }
        let node: FolderNode
        /// For each level above: does its line continue below this row?
        let lines: [Bool]
        let last: Bool
        let parent: UUID?
        let before: UUID?
        let after: UUID?
    }
    private var rows: [Row] {
        func list(_ all: [FolderNode], _ lines: [Bool], _ parent: UUID?) -> [Row] {
            all.enumerated().flatMap { i, n -> [Row] in
                let last = i == all.count - 1
                return [Row(node: n, lines: lines, last: last, parent: parent, before: i > 0 ? all[i - 1].id : nil, after: last ? nil : all[i + 1].id)] + list(n.children, lines + [!last], n.id)
            }
        }
        return list(place.folders, [], nil)
    }

    private var step: CGFloat { small ? 20 : 26 }
    private func edit(_ change: (inout [FolderNode]) -> Void) { withAnimation(.easeOut(duration: 0.2)) { change(&place.folders) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            root.overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 2).opacity(Drag.shared.spot == AnyHashable(Spot(owner: id, folder: nil, zone: 0)) ? 1 : 0))
                .onDrop(of: [Drag.type], delegate: DropArea(owner: id) { item, _ in
                    if case .token = item { nil } else { AnyHashable(Spot(owner: id, folder: nil, zone: 0)) }
                } drop: { item, _ in drop(item, nil, 0) })
            ForEach(rows) { r in
                VStack(alignment: .leading, spacing: 0) {
                    row(r)
                    if open == r.id { details(r).transition(.opacity) }
                }.transition(.opacity)
            }
            palette.padding(.top, 16)
        }
        .environment(\.defaultMinListRowHeight, 0)
    }

    // MARK: One folder

    private func height(_ n: FolderNode) -> CGFloat { n.template.tokens.isEmpty ? (small ? 38 : 44) : (small ? 48 : 54) }

    private func row(_ r: Row) -> some View {
        let n = r.node, h = height(n), isOpen = open == n.id
        let zone = (Drag.shared.spot?.base as? Spot).flatMap { $0.owner == id && $0.folder == n.id ? $0.zone : nil }
        return HStack(spacing: 0) {
            guides(r, h)
            HStack(spacing: small ? 7 : 10) {
                FolderIcon(color: isIdle(n) ? Theme.border : Theme.accent)
                // Without room for both, the name is never cut. The file types move below it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) { title(n); if let e = explained(n) { Text(e).font(.lexend(11)).foregroundStyle(Theme.muted).lineLimit(1).accessibilityHidden(true) } }
                        Spacer(minLength: 6)
                        kindMenu(n, height: 28)
                    }
                    VStack(alignment: .leading, spacing: 0) { title(n); kindMenu(n, height: 18) }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Menu { actions(r) } label: { Image(systemName: "ellipsis").frame(width: 24, height: 28).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(QuietButton()).menuIndicator(.hidden).fixedSize().accessibilityLabel(L("More", "Mehr"))
            }
            .padding(.horizontal, 8).frame(height: h - 4)
            .background(isOpen ? Theme.bg : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 2).opacity(zone == 0 ? 1 : 0))
            .overlay(alignment: zone == -1 ? .top : .bottom) { Capsule().fill(Theme.accent).frame(height: 3).offset(y: zone == -1 ? -3.5 : 3.5).opacity(zone == -1 || zone == 1 ? 1 : 0) }
            .contentShape(Rectangle())
            .onClick { withAnimation(.easeOut(duration: 0.2)) { open = isOpen ? nil : n.id } }
            .onDrag { Drag.shared.start(.folder(n.id), id) } preview: { Text(name(n)).font(.lexend(14, .medium)).padding(10) }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: L("Edit", "Bearbeiten")) { open = isOpen ? nil : n.id }
        }
        .frame(height: h)
        .onDrop(of: [Drag.type], delegate: DropArea(owner: id) { item, at in
            place(for: item, n.id, at.y / h).map { AnyHashable(Spot(owner: id, folder: n.id, zone: $0)) }
        } drop: { item, at in if let z = place(for: item, n.id, at.y / h) { drop(item, n.id, z) } })
    }

    /// A template shows its placeholders, a card shows the real folders.
    private func name(_ n: FolderNode) -> String { sample.live ? sample.name(n, place, in: profile) : n.template.signs.isEmpty ? L("Without a name", "Ohne Namen") : n.template.signs }
    private func explained(_ n: FolderNode) -> String? {
        if n.template.tokens.isEmpty { return nil }
        if sample.live { return n.template.signs }
        let real = sample.name(n, place, in: profile)
        return real == n.template.signs ? nil : L("e.g. ", "z. B. ") + real
    }
    private func title(_ n: FolderNode) -> some View { Text(name(n)).font(.lexend(small ? 13 : 15, .medium)).lineLimit(1).truncationMode(.middle) }

    private func kindMenu(_ n: FolderNode, height: CGFloat) -> some View {
        Menu { kinds(n) } label: {
            HStack(spacing: 5) {
                Text(kind(n, short: true)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }.font(.lexend(small ? 12 : 13)).frame(height: height).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(QuietButton()).menuIndicator(.hidden).fixedSize().help(kind(n))
            .accessibilityLabel(L("What goes into this folder", "Was in diesen Ordner kommt")).accessibilityValue(kind(n))
    }

    /// The lines that connect a folder with the one it is in.
    private func guides(_ r: Row, _ h: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(r.lines.enumerated()), id: \.offset) { _, on in Rectangle().fill(on ? Theme.border : .clear).frame(width: 1).frame(width: step) }
            Path { p in
                p.move(to: CGPoint(x: step / 2, y: 0)); p.addLine(to: CGPoint(x: step / 2, y: r.last ? h / 2 : h))
                p.move(to: CGPoint(x: step / 2, y: h / 2)); p.addLine(to: CGPoint(x: step, y: h / 2))
            }.stroke(Theme.border, lineWidth: 1).frame(width: step)
        }.frame(height: h).padding(.leading, small ? 4 : 10).accessibilityHidden(true)
    }

    private func details(_ r: Row) -> some View {
        let n = r.node
        return VStack(alignment: .leading, spacing: 10) {
            NameEditor(text: Binding(get: { place.folders.find(n.id)?.name ?? "" }, set: { new in place.folders.change(n.id) { $0.name = new } }),
                       all: FolderToken.allCases.map { Placeholder(id: $0.key, title: $0.sign, help: $0.help) }, label: L("Folder name", "Ordnername"), small: small, owner: id)
            if n.contains(.counter) {
                Text(L("The highest number in the folder is continued. Your first number sets the digits.", "Die höchste Nummer im Ordner wird weitergezählt. Deine erste Nummer legt die Stellen fest.")).font(.lexend(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            contents(n)
        }.padding(.leading, (small ? 4 : 10) + step * CGFloat(r.lines.count + 1) + 8).padding(.top, 4).padding(.bottom, 14)
            .background(alignment: .leading) {
                // The lines go on next to the open folder.
                HStack(spacing: 0) { ForEach(Array((r.lines + [!r.last]).enumerated()), id: \.offset) { _, on in Rectangle().fill(on ? Theme.border : .clear).frame(width: 1).frame(width: step) } }.padding(.leading, small ? 4 : 10)
            }
    }

    /// Everything that goes into a folder, switched on and off with a click.
    private func contents(_ n: FolderNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("What goes in here", "Was hier hineinkommt")).font(.lexend(small ? 12 : 13, .semibold)).padding(.top, 4)
            Flow(gap: 6) {
                ForEach(offered) { c in
                    let on = n.categories.contains(c)
                    Button(c.kindTitle) { toggle(c, n) }.buttonStyle(Chip(on: on, height: 30)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
                }
                Button(L("Everything else", "Alles andere")) { edit { $0.assignRest(to: n.takesRest ? nil : n.id) } }.buttonStyle(Chip(on: n.takesRest, height: 30)).fixedSize().accessibilityAddTraits(n.takesRest ? .isSelected : [])
                let empty = !n.hasTypes && !n.takesRest
                Button(emptyTitle(n)) { clear(n) }.buttonStyle(Chip(on: empty, height: 30)).fixedSize().accessibilityAddTraits(empty ? .isSelected : [])
            }
            ExtensionChips(list: Binding(get: { place.folders.find(n.id)?.extensions ?? [] }, set: { new in
                edit { all in
                    let old = all.find(n.id)?.extensions ?? []
                    for e in new where !old.contains(e) { all.assign(extension: e, to: n.id) }
                    all.change(n.id) { $0.extensions = new }
                }
            }), prompt: L("Extension, e.g. mp4", "Endung, z. B. mp4"))
        }
    }

    private var offered: [MediaCategory] { MediaCategory.recordings.filter { place.categories.isEmpty || place.categories.contains($0) } }
    private func toggle(_ c: MediaCategory, _ n: FolderNode) { edit { if n.categories.contains(c) { $0.change(n.id) { $0.categories.remove(c) } } else { $0.assign(c, to: n.id) } } }
    private func clear(_ n: FolderNode) { edit { $0.change(n.id) { $0.categories = []; $0.extensions = []; $0.takesRest = false } } }
    private func emptyTitle(_ n: FolderNode) -> String { n.children.isEmpty ? L("Stays empty", "Bleibt leer") : L("Only folders", "Nur Ordner") }

    private func isIdle(_ n: FolderNode) -> Bool {
        if n.takesRest || !n.extensions.isEmpty || n.categories.contains(where: { !elsewhere.contains($0) }) { return false }
        return n.children.allSatisfy(isIdle)
    }

    private func kind(_ n: FolderNode, short: Bool = false) -> String {
        if n.staysEmpty { return L("stays empty", "bleibt leer") }
        let own = MediaCategory.recordings.filter(n.categories.contains)
        if !own.isEmpty, n.extensions.isEmpty, !n.takesRest, own.allSatisfy(elsewhere.contains) { return L("has its own tab", "eigener Reiter") }
        let all = own.map(\.kindTitle) + n.extensions.map { "." + $0 } + (n.takesRest ? [L("everything else", "alles andere")] : [])
        let room = small ? 1 : 2
        if short, all.count > room { return all.prefix(room).joined(separator: ", ") + " +\(all.count - room)" }
        return all.isEmpty ? L("only folders", "nur Ordner") : all.joined(separator: ", ")
    }

    @ViewBuilder private func kinds(_ n: FolderNode) -> some View {
        check(emptyTitle(n), !n.hasTypes && !n.takesRest) { clear(n) }
        Divider()
        ForEach(offered) { c in check(c.kindTitle, n.categories.contains(c)) { toggle(c, n) } }
        check(L("Everything else", "Alles andere"), n.takesRest) { edit { $0.assignRest(to: n.takesRest ? nil : n.id) } }
        Divider()
        ForEach(n.extensions, id: \.self) { e in check("." + e, true) { edit { $0.change(n.id) { $0.extensions.removeAll { $0 == e } } } } }
        Button(L("Add an extension…", "Endung hinzufügen …")) { open = n.id }
    }
    private func check(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { if on { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }

    @ViewBuilder private func actions(_ r: Row) -> some View {
        let id = r.id
        Button(L("Rename…", "Umbenennen …")) { withAnimation(.easeOut(duration: 0.2)) { open = id } }
        Button(L("New Folder Inside", "Neuer Ordner darin")) { create(.inside(id)) }
        Divider()
        Button(L("Move Up", "Nach oben")) { if let b = r.before { edit { $0.move(id, .before(b)) } } }.disabled(r.before == nil)
        Button(L("Move Down", "Nach unten")) { if let a = r.after { edit { $0.move(id, .after(a)) } } }.disabled(r.after == nil)
        Button(L("Move Out", "Eine Ebene höher")) { if let p = r.parent { edit { $0.move(id, .after(p)) } } }.disabled(r.parent == nil)
        Button(L("Move into the Folder Above", "In den Ordner darüber")) { if let b = r.before { edit { $0.move(id, .inside(b)) } } }.disabled(r.before == nil)
        Divider()
        Button(r.node.children.isEmpty ? L("Remove", "Entfernen") : L("Remove, Keep What Is Inside", "Entfernen, Inhalt behalten")) { remove(r) }
    }

    /// Its files go to the folder it was in, so nothing ends up in an unexpected place.
    private func remove(_ r: Row) {
        let n = r.node
        edit { all in
            all.dissolve(n.id)
            if n.takesRest { all.assignRest(to: r.parent) }
        }
        if open == n.id { open = nil }
    }

    // MARK: Dropping

    private struct Spot: Hashable { let owner: UUID; let folder: UUID?; let zone: Int }

    /// -1 above, 0 inside, 1 below. Nil refuses the item.
    private func place(for item: Drag.Item, _ target: UUID, _ y: CGFloat) -> Int? {
        switch item {
        case .token: return nil
        case .level(.some): return 0
        case .level(nil): break
        case .folder(let moved):
            guard moved != target, place.folders.find(moved)?.children.find(target) == nil else { return nil }
        }
        return y < 0.28 ? -1 : y > 0.72 ? 1 : 0
    }

    private func drop(_ item: Drag.Item, _ target: UUID?, _ zone: Int) {
        let spot: FolderSpot = target.map { zone < 0 ? .before($0) : zone > 0 ? .after($0) : .inside($0) } ?? .root
        switch item {
        case .folder(let moved): place.folders.move(moved, spot)
        case .level(let token?): level(token, in: target)
        case .level(nil): create(spot)
        case .token: break
        }
    }

    private func create(_ spot: FolderSpot) {
        let n = FolderNode(name: L("New folder", "Neuer Ordner"))
        edit { $0.put(n, spot) }
        open = n.id
    }

    private func level(_ token: FolderToken, in target: UUID?) {
        let n = FolderNode(name: token.marker)
        edit { $0.addLevel(n, in: target) }
    }

    // MARK: Palette

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Drag into the tree or click:", "In den Baum ziehen oder anklicken:")).font(.lexend(small ? 12 : 13)).foregroundStyle(Theme.muted)
            Flow(gap: 8) {
                piece(nil)
                ForEach(FolderToken.allCases.filter { $0 != .project || place.project == nil }) { piece($0) }
            }
        }
    }

    private func piece(_ token: FolderToken?) -> some View {
        let title = token?.sign ?? L("Folder", "Ordner")
        return HStack(spacing: 6) {
            Image(systemName: token == nil ? "folder" : "folder.badge.gearshape").font(.system(size: small ? 10 : 12))
            Text(title)
        }
        .font(.lexend(small ? 11 : 13, .medium)).foregroundStyle(Theme.text).padding(.horizontal, small ? 10 : 13).frame(height: small ? 32 : 40)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))).contentShape(Rectangle())
        .onClick {
            // Without a selection, new levels go into the project. The project itself is always the outer folder.
            let target = token == .project ? nil : open ?? place.project?.id
            if let token { level(token, in: target) } else { create(target.map { .inside($0) } ?? .root) }
        }
        .onDrag { Drag.shared.start(.level(token), id) }
        .help(token?.help ?? L("A folder with a fixed name", "Ein Ordner mit festem Namen"))
        .accessibilityElement().accessibilityLabel(L("Add folder: \(title)", "Ordner hinzufügen: \(title)")).accessibilityAddTraits(.isButton)
    }
}
