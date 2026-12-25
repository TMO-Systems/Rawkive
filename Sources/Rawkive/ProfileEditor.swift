import AppKit
import RawkiveCore
import SwiftUI

@MainActor func chooseFolder(start: String = "") -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
    panel.prompt = L("Choose", "Auswählen")
    if !start.isEmpty { panel.directoryURL = URL(fileURLWithPath: start) }
    return panel.runModal() == .OK ? panel.url?.path : nil
}

struct FolderField: View {
    let title: String
    @Binding var path: String
    var placeholder = L("Not chosen", "Nicht gewählt")
    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(path.isEmpty ? placeholder : shortPath(path)).foregroundStyle(path.isEmpty ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.middle).help(path)
                if !path.isEmpty, placeholder != L("Not chosen", "Nicht gewählt") {
                    Button { path = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel(L("Clear", "Entfernen"))
                }
                Button(L("Choose…", "Auswählen …")) { if let p = chooseFolder(start: path) { path = p } }
            }
        }
    }
}

/// Editable list of extensions, written with spaces or commas.
struct ExtensionField: View {
    let title: String
    @Binding var list: [String]
    @State private var text = ""
    var body: some View {
        TextField(title, text: $text, prompt: Text("mp4, thm"))
            .onAppear { text = list.joined(separator: ", ") }
            .onChange(of: text) { _, new in list = parseExtensions(new) }
    }
}

func parseExtensions(_ text: String) -> [String] {
    text.lowercased().split { " ,;".contains($0) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".*")) }.filter { !$0.isEmpty }
}

/// All settings of a profile. Used for saved profiles and for a single run.
struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var profile: Profile
    /// Set while a card is open.
    var card: Volume?

    var body: some View {
        Section(L("Destination", "Ziel")) {
            Picker(L("Sort into", "Aufteilen"), selection: $profile.mode) {
                ForEach(DestinationMode.allCases) { Text($0.title).tag($0) }
            }
            FolderField(title: profile.mode == .single ? L("Folder", "Zielordner") : L("Folder for everything else", "Zielordner für alles andere"), path: $profile.basePath)
            switch profile.mode {
            case .single: EmptyView()
            case .perCategory:
                ForEach(MediaCategory.allCases.filter { $0 != .sidecar }) { c in
                    FolderField(title: c.title, path: Binding(get: { profile.categoryPaths[c.rawValue] ?? "" }, set: { profile.categoryPaths[c.rawValue] = $0 }), placeholder: L("Like everything else", "Wie alles andere"))
                }
            case .rules: rules
            case .perCard: cards
            }
        }
        Section {
            ForEach(Array(profile.levels.enumerated()), id: \.element) { i, level in
                HStack {
                    Text("\(i + 1).").foregroundStyle(.secondary).monospacedDigit()
                    Text(level.title)
                    Spacer()
                    Button { profile.levels.swapAt(i, i - 1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).accessibilityLabel(L("Move up", "Nach oben"))
                    Button { profile.levels.swapAt(i, i + 1) } label: { Image(systemName: "chevron.down") }.disabled(i == profile.levels.count - 1).accessibilityLabel(L("Move down", "Nach unten"))
                    Button { profile.levels.remove(at: i) } label: { Image(systemName: "minus.circle") }.accessibilityLabel(L("Remove", "Entfernen"))
                }.buttonStyle(.borderless)
            }
            Menu(L("Add level", "Ebene hinzufügen")) {
                ForEach(FolderLevel.allCases.filter { !profile.levels.contains($0) }) { level in
                    Button(level.title) { profile.levels.append(level) }
                }
            }.disabled(profile.levels.count == FolderLevel.allCases.count).fixedSize()
        } header: { Text(L("Subfolders", "Unterordner")) } footer: {
            Text(L("Folders are nested in this order.", "Die Ordner werden in dieser Reihenfolge verschachtelt.")).foregroundStyle(.secondary)
        }
        if profile.levels.contains(.type) { typeFolders }
        Section(L("What to copy", "Was kopiert wird")) {
            ForEach(MediaCategory.allCases) { c in
                Toggle(c.title, isOn: member(c, $profile.categories))
            }
            ExtensionField(title: L("Never copy these extensions", "Diese Endungen nie kopieren"), list: $profile.excludedExtensions)
            Toggle(L("Skip files copied earlier", "Früher kopierte Dateien überspringen"), isOn: $profile.skipKnown)
        }
        Section {
            Toggle(L("Rename files", "Dateien umbenennen"), isOn: $profile.renameEnabled)
            if profile.renameEnabled {
                TextField(L("Pattern", "Muster"), text: $profile.renamePattern)
                Text(L("Available: ", "Möglich: ") + "{date} {time} {camera} {project} {name} {number}").font(.caption).foregroundStyle(.secondary)
                Text(L("360° footage keeps its names, or the maker's software cannot match it.", "360°-Aufnahmen behalten ihren Namen, sonst findet die Herstellersoftware sie nicht.")).font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text(L("File names", "Dateinamen")) }
        Section(L("After copying", "Nach dem Kopieren")) {
            Toggle(isOn: $profile.deleteAfterCopy) {
                Text(L("Delete originals from the card", "Originale von der Karte löschen"))
                Text(L("Only files with a verified copy. This cannot be undone.", "Nur Dateien mit geprüfter Kopie. Das lässt sich nicht rückgängig machen."))
            }.disabled(card?.readOnly == true)
            Toggle(L("Eject the card", "Karte auswerfen"), isOn: $profile.ejectAfterCopy)
        }
    }

    private func member<T: Hashable>(_ value: T, _ set: Binding<Set<T>>) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(value) }, set: { if $0 { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) } })
    }

    private var rules: some View {
        Group {
            ForEach($profile.rules) { $rule in
                HStack {
                    Picker("", selection: $rule.category) {
                        Text(L("All types", "Alle Typen")).tag(MediaCategory?.none)
                        ForEach(MediaCategory.allCases.filter { $0 != .sidecar }) { Text($0.title).tag(MediaCategory?.some($0)) }
                    }.labelsHidden().accessibilityLabel(L("File type", "Dateityp"))
                    Picker("", selection: $rule.device) {
                        Text(L("All devices", "Alle Geräte")).tag(DeviceKind?.none)
                        ForEach(DeviceKind.allCases.filter { $0 != .unknown }) { Text($0.title).tag(DeviceKind?.some($0)) }
                    }.labelsHidden().accessibilityLabel(L("Device", "Gerät"))
                    Button(rule.path.isEmpty ? L("Choose…", "Auswählen …") : URL(fileURLWithPath: rule.path).lastPathComponent) {
                        if let p = chooseFolder(start: rule.path) { rule.path = p }
                    }.help(rule.path)
                    Button { profile.rules.removeAll { $0.id == rule.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).accessibilityLabel(L("Remove", "Entfernen"))
                }
            }
            Button(L("Add rule", "Regel hinzufügen")) { profile.rules.append(DestinationRule()) }
            Text(L("The first matching rule applies.", "Die erste passende Regel gilt.")).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var cards: some View {
        if let card {
            FolderField(title: L("This card (\(card.name))", "Diese Karte (\(card.name))"), path: Binding(get: { profile.cardPaths[card.id] ?? "" }, set: { profile.cardPaths[card.id] = $0.isEmpty ? nil : $0 }), placeholder: L("Like everything else", "Wie alles andere"))
        } else {
            Text(L("Insert a card, choose its folder there and save it to the profile. Saved cards: \(profile.cardPaths.count)", "Karte einstecken, dort den Ordner wählen und im Profil speichern. Gespeicherte Karten: \(profile.cardPaths.count)")).foregroundStyle(.secondary)
        }
    }

    private var typeFolders: some View {
        Section(L("File type folders", "Ordner für Dateitypen")) {
            ForEach($profile.typeFolders) { $folder in
                DisclosureGroup {
                    TextField(L("Folder name", "Ordnername"), text: $folder.name)
                    ForEach(MediaCategory.allCases.filter { $0 != .sidecar }) { c in Toggle(c.title, isOn: member(c, $folder.categories)) }
                    ExtensionField(title: L("Also these extensions", "Zusätzlich diese Endungen"), list: $folder.extensions)
                    Button(L("Remove Folder", "Ordner entfernen"), role: .destructive) { profile.typeFolders.removeAll { $0.id == folder.id } }
                } label: {
                    LabeledContent {
                        Text((MediaCategory.allCases.filter(folder.categories.contains).map(\.title) + folder.extensions.map { "." + $0 }).joined(separator: ", "))
                    } label: { Label(folder.name, systemImage: "folder") }
                }
            }
            Button(L("Add folder", "Ordner hinzufügen")) { profile.typeFolders.append(TypeFolder(name: L("New folder", "Neuer Ordner"), categories: [])) }
        }
    }
}
