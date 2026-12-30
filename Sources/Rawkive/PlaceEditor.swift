import AppKit
import RawkiveCore
import SwiftUI

@MainActor func chooseFolder(start: String = "") -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
    panel.prompt = L("Choose", "Auswählen")
    if !start.isEmpty { panel.directoryURL = URL(fileURLWithPath: start) }
    // The small window floats above everything and would cover the dialog.
    let small = NSApp.windows.first { $0 is CardPanel && $0.isVisible }
    small?.orderOut(nil)
    if small != nil { NSApp.activate(ignoringOtherApps: true) }
    defer { small?.orderFrontRegardless(); small?.makeKey() }
    return panel.runModal() == .OK ? panel.url?.path : nil
}

/// Folder field for the lists in the setup guide.
struct FolderField: View {
    let title: String
    @Binding var path: String
    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(path.isEmpty ? L("Not chosen", "Nicht gewählt") : shortPath(path)).foregroundStyle(path.isEmpty ? .secondary : .primary).lineLimit(1).truncationMode(.middle).help(path)
                Button(L("Choose…", "Auswählen …")) { if let p = chooseFolder(start: path) { path = p } }
            }
        }.labeledContentStyle(ButtonRow())
    }
}

func parseExtensions(_ text: String) -> [String] {
    text.lowercased().split { " ,;".contains($0) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".*")) }.filter { !$0.isEmpty }
}

/// Extensions as chips. Return, a comma or a space adds one.
struct ExtensionChips: View {
    @Binding var list: [String]
    let prompt: String
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        Flow(gap: 6) {
            ForEach(list, id: \.self) { e in
                Button { list.removeAll { $0 == e } } label: { HStack(spacing: 6) { Text("." + e); Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).opacity(0.55) } }
                    .buttonStyle(Chip(on: true, height: 30)).fixedSize().accessibilityLabel(L("Remove .\(e)", ".\(e) entfernen"))
            }
            HStack(spacing: 0) {
                TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.muted)).textFieldStyle(.plain).font(.lexend(13)).focused($typing).accessibilityLabel(prompt)
                    .onSubmit { add(); typing = true }
                    .onChange(of: text) { _, new in if new.contains(where: { " ,;".contains($0) }) { add() } }
                    .onChange(of: typing) { _, now in if !now { add() } }
                Button { add() } label: { Image(systemName: "plus").font(.system(size: 10, weight: .bold)).frame(width: 28, height: 30).contentShape(Rectangle()) }.buttonStyle(QuietButton()).accessibilityLabel(L("Add extension", "Endung hinzufügen"))
            }.padding(.leading, 11).frame(width: 190, height: 30).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.borderInput))
        }
    }

    private func add() {
        let new = parseExtensions(text).filter { !list.contains($0) }
        if !text.isEmpty { text = "" }
        var seen = Set<String>()
        if !new.isEmpty { list += new.filter { seen.insert($0).inserted } }
    }
}

// MARK: Building blocks

/// A folder on disk. A click chooses another one.
struct PathField: View {
    @Binding var path: String
    /// Shown while nothing is chosen.
    var empty = L("Choose a folder", "Ordner auswählen")
    var start = ""
    var clearable = false
    /// Read out for the button that empties the field.
    var clearLabel = L("Use the common folder", "Gemeinsamen Ordner verwenden")
    var height: CGFloat = 48
    @State private var over = false

    var body: some View {
        Button { if let p = chooseFolder(start: path.isEmpty ? start : path) { path = p } } label: {
            HStack(spacing: 10) {
                FolderIcon(color: path.isEmpty ? Theme.border : Theme.accent)
                Text(path.isEmpty ? empty : shortPath(path)).font(.lexend(height < 40 ? 13 : 15)).foregroundStyle(path.isEmpty ? Theme.muted : Theme.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(L("Change", "Ändern")).font(.lexend(13)).foregroundStyle(over ? Theme.text : Theme.muted).padding(.trailing, clearable && !path.isEmpty ? 26 : 0)
            }.padding(.horizontal, 14).frame(minHeight: height).background(Theme.bg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(over ? Theme.muted : Theme.borderInput)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(path).onHover { over = $0 }.animation(.easeOut(duration: 0.15), value: over)
            .overlay(alignment: .trailing) {
                if clearable, !path.isEmpty {
                    Button { path = "" } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 36, height: height).contentShape(Rectangle()) }
                        .buttonStyle(QuietButton()).accessibilityLabel(clearLabel).help(clearLabel)
                }
            }
    }
}

/// Other places that get every file.
struct BackupsField: View {
    @Binding var profile: Profile
    var small = false
    /// Set for one import. A missing drive can be left out there.
    var session: CardSession?
    private var height: CGFloat { small ? 36 : 48 }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 8 : 12) {
            ForEach(profile.backups) { b in
                VStack(alignment: .leading, spacing: 6) {
                    PathField(path: path(b), clearable: true, clearLabel: L("Remove this backup", "Dieses Backup entfernen"), height: height)
                        .accessibilityLabel(L("Folder for a backup", "Ordner für ein Backup")).accessibilityValue(b.path)
                    SelectField(text: b.layout.title, height: small ? 30 : 38) { ForEach(BackupPlace.Layout.allCases) { l in Button(l.title) { change(b) { $0.layout = l } } } }
                        .accessibilityLabel(L("Folders of the backup", "Ordner des Backups")).accessibilityValue(b.layout.title)
                    state(b)
                }
            }
            if profile.layout == .project, profile.backups.contains(where: { $0.layout == .card }) { WholeCardToggle(profile: $profile, small: small) }
            if profile.backups.count > 0 {
                SelectField(text: profile.backupOrder.title, height: small ? 30 : 38) { ForEach(BackupOrder.allCases) { o in Button(o.title) { profile.backupOrder = o } } }
                    .accessibilityLabel(L("Order", "Reihenfolge")).accessibilityValue(profile.backupOrder.title)
            }
            Button { if let p = chooseFolder(start: profile.backups.last?.path ?? "") { profile.backups.append(BackupPlace(path: p)) } } label: {
                Label(L("Backup Place", "Backup-Ort"), systemImage: "plus")
            }.buttonStyle(SideButton(height: small ? 32 : 40)).accessibilityLabel(L("Add a backup place", "Backup-Ort hinzufügen"))
        }
    }

    @ViewBuilder private func state(_ b: BackupPlace) -> some View {
        if let drive = PathPlanner.missingVolume(b.url) {
            if let session, session.active.backups.contains(where: { $0.id == b.id }) {
                Button(L("Import Without “\(drive)” This Time", "Diesmal ohne „\(drive)“")) { session.leaveOut(b) }.buttonStyle(SideButton(height: 36))
                    .help(L("The template stays as it is, and the originals stay on the card.", "Die Vorlage bleibt, wie sie ist, und die Originale bleiben auf der Karte."))
            } else if session != nil { note(L("Left out this time. The originals stay on the card.", "Wird diesmal ausgelassen. Die Originale bleiben auf der Karte.")) }
            else { note(L("“\(drive)” is not connected.", "„\(drive)“ ist nicht verbunden.")) }
        } else if sameDrive(b) { note(L("This is the same drive as the main place. If it fails, both are gone.", "Das ist dasselbe Laufwerk wie beim Hauptort. Geht es kaputt, sind beide weg.")) }
    }
    private func note(_ text: String) -> some View { Text(text).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }

    private func change(_ b: BackupPlace, _ how: (inout BackupPlace) -> Void) { if let i = profile.backups.firstIndex(where: { $0.id == b.id }) { how(&profile.backups[i]) } }
    /// Without a folder the backup is gone.
    private func path(_ b: BackupPlace) -> Binding<String> {
        Binding(get: { b.path }, set: { new in if new.isEmpty { profile.backups.removeAll { $0.id == b.id } } else { change(b) { $0.path = new } } })
    }

    private func sameDrive(_ b: BackupPlace) -> Bool {
        func drive(_ url: URL) -> URL? { try? url.resourceValues(forKeys: [.volumeURLKey]).volume }
        guard !profile.basePath.isEmpty, let one = drive(b.url), let two = drive(URL(fileURLWithPath: profile.basePath)) else { return false }
        return one == two
    }
}

extension BackupPlace.Layout {
    var title: String { self == .project ? L("Same folders as the project", "Ordner wie im Projekt") : L("Folders and names as on the card", "Ordner und Namen wie auf der Karte") }
}
extension BackupOrder {
    var title: String { self == .mainFirst ? L("Main place first, then the backups", "Erst der Hauptort, dann die Backups") : L("All places at the same time", "Alle Orte gleichzeitig") }
}

/// White if chosen. Used for single and multiple choice.
struct Chip: ButtonStyle {
    let on: Bool
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.lexend(height < 40 ? 13 : 14, .medium)).foregroundStyle(on ? Theme.bg : Theme.text).lineLimit(1)
            .padding(.horizontal, height < 40 ? 11 : 17).frame(height: height)
            .background(on ? .white : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? .white : Theme.borderInput)).contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: on)
    }
}

// MARK: Names

extension MediaCategory {
    /// Photos that are not RAW, in places where both appear next to each other.
    var kindTitle: String { self == .photo ? L("JPG photos", "JPG-Fotos") : title }
}

extension Place {
    var title: String {
        if categories.isEmpty { return L("Everything", "Alles") }
        if categories == [.raw, .photo] { return L("Photos", "Fotos") }
        return MediaCategory.recordings.filter(categories.contains).map(\.kindTitle).joined(separator: ", ")
    }
}

/// Values for the names on screen: those of the card, or placeholders in brackets.
struct Sample {
    var project = ""
    var existing: String?
    var camera = ""
    /// A card is inserted, so names and numbers are the real ones.
    var live = false
    var date = Date()
    var device = DeviceKind.camera
    var cardID = ""
    var listing = FolderListing()

    func name(_ n: FolderNode, _ place: Place, in p: Profile) -> String {
        var planner = PathPlanner(profile: p, project: project.isEmpty ? FolderToken.project.sign : project, device: device, cardID: cardID, fallbackDeviceName: camera.isEmpty ? FolderToken.camera.sign : camera, listing: listing)
        planner.existingFolder = existing
        var parent: URL?
        if live, let root = p.root(for: place.categories.first ?? .photo, device: device, cardID: cardID), let path = place.folders.path({ $0.id == n.id }) {
            parent = planner.url(path.dropLast(), in: place, date: date, camera: nil, from: root)
        }
        return planner.name(n, in: place, date: date, camera: nil, inside: parent) ?? L("Without a name", "Ohne Namen")
    }
}

// MARK: Where files go

/// One tab for everything, and one for each file type that goes its own way.
struct PlaceEditor: View {
    @Binding var profile: Profile
    var sample = Sample()
    var small = false
    /// Set while a card is open.
    var card: Volume?
    @State private var tab: UUID?

    private var height: CGFloat { small ? 34 : 44 }
    private var fieldHeight: CGFloat { small ? 36 : 48 }
    private var own: Int? { profile.places.firstIndex { $0.id == tab } }
    /// The place of the open tab.
    private var place: Binding<Place> {
        guard let id = own.map({ profile.places[$0].id }) else { return $profile.main }
        return Binding(get: { profile.places.first { $0.id == id } ?? profile.main },
                       set: { new in if let i = profile.places.firstIndex(where: { $0.id == id }) { profile.places[i] = new } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 16 : 24) {
            layout
            if profile.layout == .card { whole; exceptions } else { sorted }
        }
    }

    /// Own folders, or the card as it is.
    private var layout: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow(gap: 8) {
                ForEach(BackupPlace.Layout.allCases) { l in
                    let on = profile.layout == l
                    Button(l == .project ? L("Own folders", "Eigene Ordner") : L("As on the card", "Wie auf der Karte")) { withAnimation(.easeOut(duration: 0.2)) { profile.layout = l } }
                        .buttonStyle(Chip(on: on, height: height)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if profile.layout == .card { note(L("Folders and file names stay as they are on the card. Folders for file types and new file names do not apply.", "Ordner und Dateinamen bleiben, wie sie auf der Karte sind. Ordner je Dateityp und neue Dateinamen gelten dann nicht.")) }
        }
    }
    private func note(_ text: String) -> some View { Text(text).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }

    /// The settings for a card that stays as it is.
    private var whole: some View {
        VStack(alignment: .leading, spacing: small ? 16 : 24) {
            PathField(path: $profile.basePath, height: fieldHeight)
            block(L("Project folder", "Projektordner")) {
                if let node = profile.folders.path({ $0.contains(.project) })?.last {
                    NameEditor(text: Binding(get: { profile.folders.find(node.id)?.name ?? "" }, set: { new in profile.folders.change(node.id) { $0.name = new } }),
                               all: FolderToken.allCases.map { Placeholder(id: $0.key, title: $0.sign, help: $0.help) }, label: L("Project folder", "Projektordner"), small: small)
                    note(L("e.g. ", "z. B. ") + sample.name(node, profile.main, in: profile))
                } else {
                    note(L("This template has no project folder. The cards go right into the main folder.", "Diese Vorlage hat keinen Projektordner. Die Karten kommen direkt in den Hauptordner."))
                    Button(L("Add a project folder", "Projektordner hinzufügen")) { profile.folders.insert(FolderNode(name: FolderToken.date.marker + "_" + FolderToken.project.marker), at: 0) }.buttonStyle(SideButton(height: small ? 32 : 40))
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $profile.cardFolder) {
                    Text(L("A folder for each card", "Eigener Ordner je Karte")).font(.lexend(small ? 13 : 15))
                    Hint(L("Named like the card. Without it, a card only gets one if its files would mix with those of another card.", "Heißt wie die Karte. Ohne ihn bekommt eine Karte nur dann einen, wenn sich ihre Dateien sonst mit denen einer anderen mischen würden.")).fixedSize(horizontal: false, vertical: true)
                }
                WholeCardToggle(profile: $profile, small: small)
            }
        }
    }

    private var sorted: some View {
        let p = place
        return VStack(alignment: .leading, spacing: small ? 16 : 24) {
            tabs
            TreeEditor(place: p, root: AnyView(PathField(path: p.path, empty: own == nil ? L("Choose a folder", "Ordner auswählen") : L("Same as “Everything”", "Wie bei „Alles“"), start: profile.basePath, clearable: own != nil, height: fieldHeight)),
                       sample: sample, profile: profile, elsewhere: own == nil ? Set(MediaCategory.recordings).subtracting(free) : [], small: small).id(p.wrappedValue.id)
            if own == nil { exceptions } else {
                Button(L("Remove this tab", "Diesen Reiter entfernen")) { withAnimation(.easeOut(duration: 0.2)) { if let i = own { profile.places.remove(at: i) }; tab = nil } }
                    .buttonStyle(QuietButton()).font(.lexend(13))
            }
        }
    }

    private func block<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: small ? 7 : 10) { Text(title).font(.lexend(small ? 13 : 15, .semibold)).accessibilityAddTraits(.isHeader); content() }
    }

    // MARK: Tabs

    private var tabs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow(gap: 8) {
                Button(L("Everything", "Alles")) { tab = nil }.buttonStyle(Chip(on: own == nil, height: height)).fixedSize().accessibilityAddTraits(own == nil ? .isSelected : [])
                ForEach(profile.places) { p in
                    let on = own.map { profile.places[$0].id } == p.id
                    Button(p.title) { tab = p.id }.buttonStyle(Chip(on: on, height: height)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
                }
                if !free.isEmpty {
                    Menu {
                        if free.contains(.raw), free.contains(.photo) { Button(L("All photos (RAW + JPG)", "Alle Fotos (RAW + JPG)")) { add([.raw, .photo]) } }
                        ForEach(free) { c in Button(c.kindTitle) { add([c]) } }
                    } label: { Label(L("File type", "Dateityp"), systemImage: "plus") }
                        .menuStyle(.button).buttonStyle(Chip(on: false, height: height)).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(L("Give a file type its own place", "Dateityp an einen eigenen Ort"))
                }
            }
            Text(hint).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        if let own { return L("Only for: \(profile.places[own].title). Everything here overrides “Everything”.", "Nur für: \(profile.places[own].title). Hier gilt alles anstelle von „Alles“.") }
        if profile.places.isEmpty { return L("Applies to all file types. Add a tab to send one somewhere else.", "Gilt für alle Dateitypen. Mit einem weiteren Reiter schickst du einen Typ woandershin.") }
        return L("Applies to everything without a tab of its own.", "Gilt für alles, was keinen eigenen Reiter hat.")
    }

    private var free: [MediaCategory] { MediaCategory.recordings.filter { c in !profile.places.contains { $0.categories.contains(c) } } }

    /// Starts with the settings of "Everything", reduced to the chosen types.
    private func add(_ kinds: Set<MediaCategory>) {
        let p = Place(categories: kinds, folders: profile.folders.reduced(to: kinds))
        withAnimation(.easeOut(duration: 0.2)) { profile.places.append(p); tab = p.id }
    }

    // MARK: Exceptions

    private var exceptions: some View {
        block(L("Exceptions", "Ausnahmen")) {
            VStack(alignment: .leading, spacing: 8) {
                Flow(gap: 8) {
                    Button(L("None", "Keine")) { profile.mode = .single }.buttonStyle(Chip(on: profile.mode == .single, height: height)).fixedSize()
                    Button(L("By device", "Je Gerät")) { profile.mode = .rules; if profile.rules.isEmpty { profile.rules = [DestinationRule(device: .drone)] } }.buttonStyle(Chip(on: profile.mode == .rules, height: height)).fixedSize()
                    Button(L("By card", "Je Karte")) { profile.mode = .perCard }.buttonStyle(Chip(on: profile.mode == .perCard, height: height)).fixedSize()
                }
                switch profile.mode {
                case .rules: rules
                case .perCard: cards
                default: EmptyView()
                }
            }
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($profile.rules) { $rule in
                HStack(spacing: 8) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            SelectField(text: rule.device?.title ?? L("All devices", "Alle Geräte"), height: fieldHeight) {
                                Button(L("All devices", "Alle Geräte")) { rule.device = nil }
                                ForEach(DeviceKind.allCases.filter { $0 != .unknown }) { d in Button(d.title) { rule.device = d } }
                            }.accessibilityLabel(L("Device", "Gerät"))
                            SelectField(text: rule.category?.kindTitle ?? L("All types", "Alle Typen"), height: fieldHeight) {
                                Button(L("All types", "Alle Typen")) { rule.category = nil }
                                ForEach(MediaCategory.recordings) { c in Button(c.kindTitle) { rule.category = c } }
                            }.accessibilityLabel(L("File type", "Dateityp")).disabled(profile.layout == .card)
                        }
                        PathField(path: $rule.path, start: profile.basePath, height: fieldHeight)
                    }
                    Button { profile.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "xmark").frame(width: 24, height: fieldHeight).contentShape(Rectangle()) }.buttonStyle(QuietButton()).accessibilityLabel(L("Remove", "Entfernen"))
                }
            }
            Button(L("Add exception", "Ausnahme hinzufügen")) { profile.rules.append(DestinationRule()) }.buttonStyle(QuietButton()).font(.lexend(13))
            Text(L("The first one that matches applies. A tab with its own location comes first.", "Die erste passende gilt. Ein Reiter mit eigenem Speicherort geht vor.")).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var cards: some View {
        if let card {
            PathField(path: Binding(get: { profile.cardPaths[card.id] ?? "" }, set: { profile.cardPaths[card.id] = $0.isEmpty ? nil : $0 }), empty: L("“\(card.name)” like everything else", "„\(card.name)“ wie alles andere"), start: profile.basePath, clearable: true, height: fieldHeight)
        } else {
            Text(L("Insert the card, choose its folder there and save it to the template. Saved cards: \(profile.cardPaths.count)", "Steck die Karte ein, wähle dort ihren Ordner und speichere ihn in der Vorlage. Gespeicherte Karten: \(profile.cardPaths.count)")).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: File names and selection

/// The parts of a file name.
enum FilePart: String, CaseIterable {
    case name, date, time, camera, project, number
    var sign: String { "[" + (self == .project ? L("Project name", "Projektname") : title).uppercased() + "]" }
    var title: String {
        switch self {
        case .name: L("Original name", "Originalname")
        case .date: L("Date", "Datum")
        case .time: L("Time", "Uhrzeit")
        case .camera: L("Camera", "Kamera")
        case .project: L("Project", "Projekt")
        case .number: L("Number", "Nummer")
        }
    }
}

struct FileNameEditor: View {
    @Binding var profile: Profile
    var sample = Sample()
    var small = false

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 7 : 12) {
            if small { Text(L("File name", "Dateiname")).font(.lexend(13, .semibold)) } else { Heading(L("File name", "Dateiname")) }
            if profile.layout == .card { Text(L("Names stay as they are on the card.", "Namen bleiben, wie sie auf der Karte sind.")).font(.lexend(13)).foregroundStyle(Theme.muted) } else {
            NameEditor(text: Binding(get: { profile.renameEnabled ? profile.renamePattern : "{name}" }, set: { new in
                profile.renameEnabled = !new.isEmpty && new != "{name}"
                if profile.renameEnabled { profile.renamePattern = new }
            }), all: FilePart.allCases.map { Placeholder(id: $0.rawValue, title: $0.sign) }, label: L("File name", "Dateiname"), small: small)
            Text(L("e.g. ", "z. B. ") + example).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var example: String {
        guard profile.renameEnabled else { return "DSC01234.ARW" }
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = "yyyy-MM-dd"
        let camera = sample.camera.isEmpty ? FilePart.camera.sign : sample.camera, project = sample.project.isEmpty ? FilePart.project.sign : sample.project
        let values = ["name": "DSC01234", "date": d.string(from: Date()), "time": "143205", "number": "0001", "camera": camera, "project": project]
        return (PathPlanner.clean(NameTemplate(profile.renamePattern, known: PathPlanner.fileTokens).render { values[$0] }) ?? "DSC01234") + ".ARW"
    }
}

struct SelectionEditor: View {
    @Binding var profile: Profile
    var small = false

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 7 : 12) {
            if small { Text(L("What to copy", "Was kopiert wird")).font(.lexend(13, .semibold)) } else { Heading(L("What to copy", "Was kopiert wird")) }
            Flow(gap: 8) {
                ForEach(MediaCategory.recordings + [.sidecar]) { c in
                    let on = profile.categories.contains(c)
                    Button(c.kindTitle) { if on { profile.categories.remove(c) } else { profile.categories.insert(c) } }.buttonStyle(Chip(on: on, height: small ? 34 : 44)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            include(L("Include thumbnails", "Vorschaubilder mitnehmen (Thumbnails)"), L("Small pictures the camera makes for its own screen, for example Sony, GoPro and DJI. Nothing is lost without them.", "Kleine Bilder, die die Kamera für ihren eigenen Bildschirm anlegt, zum Beispiel Sony, GoPro und DJI. Ohne sie geht nichts verloren."), $profile.skipThumbnails)
            include(L("Include preview videos", "Vorschauvideos mitnehmen (Proxys)"), L("Small versions of the videos: LRF, LRV and the folder SUB of Sony. They can help when editing.", "Kleine Versionen der Videos: LRF, LRV und der Ordner SUB von Sony. Sie können beim Schneiden helfen."), $profile.skipPreviews)
            Text(L("Never copy these extensions:", "Diese Endungen nie kopieren:")).font(.lexend(13)).foregroundStyle(Theme.muted).padding(.top, 4)
            ExtensionChips(list: $profile.excludedExtensions, prompt: L("Extension, e.g. thm", "Endung, z. B. thm"))
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Skip files that are already", "Dateien überspringen, die schon da sind")).font(.lexend(small ? 13 : 15, .semibold))
                Flow(gap: 8) {
                    choice(L("in this location", "in diesem Speicherort"), profile.skipKnown && !profile.skipAnywhere) { profile.skipKnown = true; profile.skipAnywhere = false }
                    choice(L("anywhere", "egal wo"), profile.skipKnown && profile.skipAnywhere) { profile.skipKnown = true; profile.skipAnywhere = true }
                    choice(L("never skip", "nie überspringen"), !profile.skipKnown) { profile.skipKnown = false }
                }
                Text(explanation).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 10)
        }
    }

    private func include(_ title: String, _ hint: String, _ skip: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { !skip.wrappedValue }, set: { skip.wrappedValue = !$0 })) {
            Text(title).font(.lexend(small ? 13 : 15))
            Hint(hint).fixedSize(horizontal: false, vertical: true)
        }.disabled(!profile.categories.contains(.sidecar))
    }
    private func choice(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(Chip(on: on, height: small ? 34 : 44)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
    }
    private var explanation: String {
        if !profile.skipKnown { return L("Everything on the card is imported. Existing files are never replaced.", "Alles auf der Karte wird importiert. Vorhandene Dateien werden nie ersetzt.") }
        return profile.skipAnywhere ? L("Files Rawkive has copied to any other place count as well.", "Auch was Rawkive schon an einen anderen Ort kopiert hat, zählt mit.")
            : L("Only the location of this template counts. Copies elsewhere do not matter.", "Nur der Speicherort dieser Vorlage zählt. Kopien an anderen Orten sind egal.")
    }
}

// MARK: For one import

/// Grows from the top without covering what is below.
struct Unfold: ViewModifier, Animatable {
    var height: CGFloat
    nonisolated var animatableData: CGFloat { get { height } set { height = newValue } }
    func body(content: Content) -> some View { content.frame(height: height, alignment: .top).clipped() }
}

/// Which files of this card end up in which folder.
struct TargetTree: View {
    let session: CardSession
    let place: Place
    var small = false

    var body: some View {
        let plan = session.overview[place.id] ?? [:], all = place.folders.flat(), sample = session.sample
        // The small window leaves out folders that nothing goes into.
        let rows = small ? all.filter { reached($0.node, plan) } : all
        VStack(alignment: .leading, spacing: 0) {
            if session.job.layout == .card { card(sample) } else {
            if let own = plan[place.id] { line(L("directly in this folder", "direkt in diesem Ordner"), 0, own, true) }
            ForEach(rows.prefix(small ? 9 : 40), id: \.node.id) { r in line(sample.name(r.node, place, in: session.job), r.depth, plan[r.node.id], reached(r.node, plan)) }
            if small, rows.count > 9 { Text(L("and \(folders(rows.count - 9)) more", "und \(folders(rows.count - 9)) mehr")).font(.lexend(12)).foregroundStyle(Theme.muted).padding(.top, 4).padding(.leading, 10) }
            else if rows.count < all.count, !session.overview.isEmpty { Text(L("plus \(folders(all.count - rows.count)) this card has nothing for", "dazu \(folders(all.count - rows.count)), für die nichts auf der Karte ist")).font(.lexend(12)).foregroundStyle(Theme.muted).padding(.top, 4).padding(.leading, 10) }
            }
        }.padding(.top, 2).animation(.easeOut(duration: 0.2), value: plan)
    }

    @ViewBuilder private func card(_ sample: Sample) -> some View {
        let project = place.folders.path { $0.contains(.project) } ?? []
        ForEach(Array(project.enumerated()), id: \.element.id) { i, n in line(sample.name(n, place, in: session.job), i, nil, true) }
        if let tree = session.cardTree {
            let depth = project.count + (tree.name == nil ? 0 : 1)
            if let name = tree.name { row(name, project.count, "", true) }
            ForEach(tree.folders.prefix(small ? 6 : 20), id: \.name) { f in row(f.name.isEmpty ? L("directly in this folder", "direkt in diesem Ordner") : f.name, depth, files(f.files), true) }
        }
        if session.missingInCard > 0 {
            Text(L("This is not the whole card: \(files(session.missingInCard)) \(session.missingInCard == 1 ? "stays" : "stay") behind.", "Das ist nicht die ganze Karte: \(files(session.missingInCard)) \(session.missingInCard == 1 ? "kommt" : "kommen") nicht mit."))
                .font(.lexend(small ? 12 : 13)).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }

    private func reached(_ n: FolderNode, _ plan: [UUID: [MediaCategory: Int]]) -> Bool { plan[n.id] != nil || n.children.contains { reached($0, plan) } }

    private func line(_ name: String, _ depth: Int, _ files: [MediaCategory: Int]?, _ used: Bool) -> some View {
        row(name, depth, files.map(count) ?? (used || session.overview.isEmpty ? "" : L("stays empty", "bleibt leer")), used)
    }
    private func row(_ name: String, _ depth: Int, _ text: String, _ used: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 9)).foregroundStyle(Theme.border)
            Text(name).font(.lexend(small ? 12 : 13, .medium)).foregroundStyle(used ? Theme.text : Theme.muted).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            Spacer(minLength: 4)
            Text(text).font(.lexend(12)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.tail)
        }.padding(.leading, 10 + CGFloat(depth) * (small ? 14 : 18)).frame(height: small ? 23 : 28).accessibilityElement(children: .combine)
    }
    private func count(_ files: [MediaCategory: Int]) -> String { (MediaCategory.recordings + [.sidecar]).compactMap { c in files[c].map { "\(c.kindTitle) (\($0))" } }.joined(separator: ", ") }
}

/// Also takes files that belong to no recording, so the copy is like the card.
struct WholeCardToggle: View {
    @Binding var profile: Profile
    var small = false
    var body: some View {
        Toggle(isOn: $profile.wholeCard) {
            Text(L("Include the camera's own files", "Eigene Dateien der Kamera mitnehmen")).font(.lexend(small ? 13 : 15))
            Hint(L("Small index files and everything else on the card, so the copy is complete. Only where the card stays as it is. Programs are never copied.", "Kleine Verzeichnisdateien und alles andere auf der Karte, damit die Kopie vollständig ist. Nur dort, wo die Karte bleibt, wie sie ist. Programme werden nie kopiert.")).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension DayChoice {
    var title: String {
        switch self {
        case .all: L("Everything", "Alles")
        case .last: L("Newest day", "Neuester Tag")
        case .today: L("Today", "Heute")
        }
    }
}

/// Which recordings a template takes.
struct DayChips: View {
    @Binding var profile: Profile
    var small = false
    /// Set for one import, where certain days can be picked too.
    var session: CardSession?
    private var height: CGFloat { small ? 34 : 44 }
    private var picking: Bool { session?.pickedDays != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 8 : 12) {
            Flow(gap: 8) {
                ForEach(DayChoice.allCases) { d in
                    let on = !picking && profile.days == d
                    Button(d.title) { session?.pickedDays = nil; profile.days = d }.buttonStyle(Chip(on: on, height: height)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
                }
                if let session {
                    Button(L("Certain days", "Bestimmte Tage")) { if !picking { session.pickedDays = Set(session.days.suffix(1).map(\.day)) } }
                        .buttonStyle(Chip(on: picking, height: height)).fixedSize().accessibilityAddTraits(picking ? .isSelected : [])
                }
            }
            if let session, let picked = session.pickedDays {
                Flow(gap: 6) {
                    ForEach(session.days.reversed().prefix(small ? 24 : 100), id: \.day) { d in
                        let on = picked.contains(d.day)
                        Button("\(name(d.day, session.days.map(\.day))) (\(d.files))") { if on { session.pickedDays?.remove(d.day) } else { session.pickedDays?.insert(d.day) } }
                            .buttonStyle(Chip(on: on, height: 30)).fixedSize().accessibilityAddTraits(on ? .isSelected : []).accessibilityHint(files(d.files))
                    }
                }
            }
            // The small window has no room for a switch that does nothing.
            if !small || session?.protectedFiles != 0 || profile.onlyProtected {
                Toggle(isOn: $profile.onlyProtected) {
                    Text(L("Only protected recordings", "Nur geschützte Aufnahmen")).font(.lexend(small ? 13 : 15))
                    Hint(hint).fixedSize(horizontal: false, vertical: true)
                }.disabled(session?.protectedFiles == 0 && !profile.onlyProtected)
            }
        }
    }

    private var hint: String {
        guard let n = session?.protectedFiles else { return L("Those you marked with the lock button of the camera.", "Die du an der Kamera mit der Schutztaste (Schlüsselsymbol) markiert hast.") }
        return n == 0 ? L("Nothing on this card was protected in the camera.", "Auf dieser Karte ist nichts in der Kamera geschützt.") : L("\(files(n)) on this card, marked with the lock button of the camera.", "\(files(n)) auf dieser Karte, markiert mit der Schutztaste der Kamera.")
    }

    /// The year only matters if there are several.
    private func name(_ day: String, _ all: [String]) -> String {
        let p = day.split(separator: "-").map(String.init)
        guard p.count == 3 else { return day }
        let years = Set(all.map { $0.prefix(4) }).count > 1
        return isGerman ? "\(p[2]).\(p[1])." + (years ? p[0] : "") : years ? day : "\(p[1])/\(p[2])"
    }
}

/// What this one import takes from the card.
struct ChoiceField: View {
    @Bindable var session: CardSession
    var small = false
    var body: some View { DayChips(profile: $session.job, small: small, session: session) }
}

/// The name of the choice, the same everywhere.
var protectedChoice: String { L("Also delete protected recordings", "Auch geschützte Aufnahmen löschen") }
var protectedRule: String { L("Those you protected in the camera. As always, only with a verified copy.", "Die du in der Kamera geschützt hast. Wie immer nur mit geprüfter Kopie.") }
func protectedGoes(_ n: Int) -> String {
    L("\(files(n)) \(n == 1 ? "belongs" : "belong") to recordings that you protected in the camera. Deleting them from the card cannot be undone.", n == 1 ? "1 Datei gehört zu einer Aufnahme, die du in der Kamera geschützt hast. Sie wird endgültig von der Karte gelöscht." : "\(n) Dateien gehören zu Aufnahmen, die du in der Kamera geschützt hast. Sie werden endgültig von der Karte gelöscht.")
}

/// Why originals stay although they were copied.
func protectedStays(_ n: Int) -> String {
    L("\(files(n)) \(n == 1 ? "stays" : "stay") on the card, because the recording was protected in the camera.", n == 1 ? "1 Datei bleibt auf der Karte, weil die Aufnahme in der Kamera geschützt wurde." : "\(n) Dateien bleiben auf der Karte, weil die Aufnahmen in der Kamera geschützt wurden.")
}

/// Files that are already there, and the way to import them anyway.
struct KnownNote: View {
    let session: CardSession
    /// The large window has the button next to the card.
    var hideButton = false
    var body: some View {
        if !session.skipped.isEmpty, let total = session.wanted?.files.filter(session.job.includes).count {
            VStack(alignment: .leading, spacing: 8) {
                Notice(text: text(total), icon: "checkmark.circle.fill").help(session.skipped.values.min() ?? "")
                if !hideButton { Button(session.newFiles == 0 ? L("Import Anyway", "Trotzdem importieren") : L("Copy Existing Ones Again", "Vorhandene noch einmal kopieren")) { Task { await session.start(again: true) } }.buttonStyle(SideButton(height: 36))
                    .help(L("Copies them into the folders of this template once more. Nothing is replaced.", "Kopiert sie noch einmal in die Ordner dieser Vorlage. Ersetzt wird nichts.")) }
            }
        }
    }
    /// Below the location the short way is enough.
    private func folder(_ path: String) -> String {
        let roots = session.usedPlaces.map { URL(fileURLWithPath: $0.path.isEmpty ? session.job.basePath : $0.path).resolvingSymlinksInPath().path }
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return roots.first { real.hasPrefix($0 + "/") }.map { String(real.dropFirst($0.count + 1)) } ?? shortPath(path)
    }
    private func text(_ total: Int) -> String {
        let n = session.skipped.count, example = session.skipped.values.min().map { folder(URL(fileURLWithPath: $0).deletingLastPathComponent().path) } ?? ""
        let place = session.job.skipAnywhere ? L("already imported", "schon importiert") : L("already in this location", "schon in diesem Speicherort")
        return n == total ? L("Nothing new: all files are \(place), for example in \(example).", "Nichts Neues: Alle Dateien sind \(place), zum Beispiel in \(example).")
            : L("\(n) of \(total) files are \(place) and will be skipped.", "\(n) von \(total) Dateien sind \(place) und werden übersprungen.")
    }
}

/// Shows where this card goes. Everything can be changed right here.
struct RunEditor: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: CardSession
    var small = false
    /// Room for the open editor. Nil if the page around it scrolls.
    var room: CGFloat?
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 10 : 14) {
            // The open editor of the small window shows the same fields and needs the room.
            ForEach(small && open ? [] : session.usedPlaces) { p in
                VStack(alignment: .leading, spacing: 6) {
                    if session.usedPlaces.count > 1 { Text(p.categories.isEmpty ? L("Everything else", "Alles andere") : p.title).font(.lexend(13, .medium)) }
                    PathField(path: path(p), empty: p.categories.isEmpty ? L("Choose a folder", "Ordner auswählen") : shortPath(session.job.basePath), start: session.job.basePath, height: small ? 36 : 48)
                    TargetTree(session: session, place: p, small: small)
                }.transition(.identity)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(session.job.backups.isEmpty ? L("No backup yet", "Noch kein Backup") : L("Backups to", "Backups nach")).font(.lexend(13, .medium))
                BackupsField(profile: $session.job, small: small, session: session)
                if session.missingBackups.isEmpty, session.onlyBackups > 0 {
                    Text(L("\(files(session.onlyBackups)) only lack a backup.", session.onlyBackups == 1 ? "Bei 1 Datei fehlt nur noch ein Backup." : "Bei \(session.onlyBackups) Dateien fehlt nur noch ein Backup.")).font(.lexend(13)).foregroundStyle(Theme.muted)
                }
            }
            ForEach(session.space.filter { $0.needed > 0 }) { s in
                if s.isEnough { Text(room(s)).font(.lexend(13)).foregroundStyle(Theme.muted) }
                else { Notice(text: L("Not enough space. ", "Zu wenig Speicherplatz. ") + room(s), icon: "exclamationmark.triangle.fill") }
            }
            HStack(spacing: 16) {
                Button { withAnimation(.easeInOut(duration: 0.25)) { open.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                        Text(small ? L("Customize", "Anpassen") : L("Folders and names", "Ordner und Namen anpassen"))
                    }
                }.accessibilityValue(open ? L("open", "geöffnet") : L("closed", "geschlossen"))
                Spacer(minLength: 0)
                if session.isChanged {
                    Button(L("Reset", "Zurücksetzen")) { if let p = model.profiles.first(where: { $0.id == session.job.id }) { session.use(p) } }
                    Button(L("Save to Template", "In Vorlage speichern")) { model.saveJob(session.job) }
                }
            }.buttonStyle(QuietButton()).font(.lexend(13)).lineLimit(1)
            if open {
                if let room { ScrollView { editor.padding(14) }.frame(height: room).background(Theme.panel, in: RoundedRectangle(cornerRadius: 10)).transition(.modifier(active: Unfold(height: 0), identity: Unfold(height: room))) }
                else { editor.padding(20).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12)).transition(.opacity) }
            }
        }
    }

    private func room(_ s: DriveSpace) -> String { L("\(s.name): \(bytes(s.needed)) needed, \(bytes(s.available)) free", "\(s.name): \(bytes(s.needed)) nötig, \(bytes(s.available)) frei") }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 20) {
            PlaceEditor(profile: $session.job, sample: session.sample, small: true, card: session.volume)
            FileNameEditor(profile: $session.job, sample: session.sample, small: true)
            SelectionEditor(profile: $session.job, small: true)
        }
    }

    private func path(_ p: Place) -> Binding<String> {
        Binding(get: { p.path }, set: { new in
            if p.categories.isEmpty { session.job.basePath = new }
            else if let i = session.job.places.firstIndex(where: { $0.id == p.id }) { session.job.places[i].path = new }
        })
    }
}
