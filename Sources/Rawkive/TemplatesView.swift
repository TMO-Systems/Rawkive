import RawkiveCore
import SwiftUI

struct TemplatesView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: UUID?
    @State private var deleting = false

    private var id: UUID { selected.flatMap { s in model.profiles.contains { $0.id == s } ? s : nil } ?? model.profiles[0].id }
    /// Changes stay a draft until they are saved.
    private var draft: Binding<Profile> {
        let id = id
        return Binding(get: { model.drafts[id] ?? model.profiles.first { $0.id == id } ?? model.profiles[0] },
                       set: { new in model.drafts[id] = model.profiles.first { $0.id == id } == new ? nil : new })
    }

    var body: some View {
        let p = draft
        Page {
            HStack {
                PageTitle(L("Templates", "Vorlagen"))
                Spacer()
                if !model.drafts.isEmpty { Button(L("Discard Changes", "Änderungen verwerfen")) { model.drafts = [:] }.buttonStyle(SideButton()) }
                Button { save() } label: { Text(model.drafts.isEmpty ? L("Saved", "Gespeichert") : L("Save", "Speichern")).frame(minWidth: 102).contentTransition(.opacity) }
                    .buttonStyle(MainButton()).keyboardShortcut("s").disabled(model.drafts.isEmpty).animation(.easeOut(duration: 0.2), value: model.drafts.isEmpty)
            }
            Flow(gap: 8) {
                ForEach(model.profiles) { t in
                    let on = t.id == id
                    Button { selected = t.id } label: {
                        Text(model.drafts[t.id]?.name ?? t.name).font(.lexend(15, .medium)).foregroundStyle(on ? Theme.bg : Theme.text).padding(.horizontal, 20).frame(height: 44)
                            .background(on ? .white : Theme.panel, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        .contextMenu {
                            Button(L("Duplicate", "Duplizieren")) { duplicate(model.drafts[t.id] ?? t) }
                            Button(L("Delete…", "Löschen …"), role: .destructive) { selected = t.id; deleting = true }.disabled(model.profiles.count < 2)
                        }
                }
                Menu {
                    Button(L("New template", "Neue Vorlage")) {
                        var n = AppModel.designTemplates(model.defaultProfile.basePath)[0]
                        n.name = L("New template", "Neue Vorlage"); n.autoDevices = []
                        insert(n)
                    }
                    Button(L("Duplicate “\(p.wrappedValue.name)”", "„\(p.wrappedValue.name)“ duplizieren")) { duplicate(p.wrappedValue) }
                } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border)).contentShape(Rectangle())
                }.menuStyle(.button).buttonStyle(QuietButton()).menuIndicator(.hidden).fixedSize().accessibilityLabel(L("Add a template", "Vorlage hinzufügen"))
            }.animation(.easeOut(duration: 0.2), value: id)
            Columns(bases: (440, 300), grow: (3, 2), gap: 48) {
                TabPanel(title: example(p.wrappedValue)) { PlaceEditor(profile: p, sample: sample).padding(20).id(id) }
                VStack(alignment: .leading, spacing: 36) {
                    general(p)
                    VStack(alignment: .leading, spacing: 12) {
                        Heading("Backups")
                        BackupsField(profile: p)
                        Text(L("Every file also goes to these places and is checked there. Rawkive reads from the card or from the main place, whichever is faster.", "Jede Datei kommt auch an diese Orte und wird dort geprüft. Rawkive liest dafür von der Karte oder vom Hauptort, je nachdem, was schneller ist.")).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }.id(id)
                    VStack(alignment: .leading, spacing: 12) {
                        Heading(L("Afterwards open the project with", "Danach Projekt öffnen mit"))
                        EditorField(editor: p.openIn, height: 48)
                        if p.wrappedValue.openIn != nil { Text(L("Adds the photos to the open catalog, with one collection per folder. They stay where they are.", "Nimmt die Fotos in den geöffneten Katalog auf, mit einer Sammlung je Ordner. Sie bleiben, wo sie sind.")).font(.lexend(13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
                    }.id(id)
                    FileNameEditor(profile: p, sample: sample)
                    VStack(alignment: .leading, spacing: 0) {
                        Heading(L("When a card is inserted", "Beim Einstecken einer Karte")).padding(.bottom, 4)
                        option(L("Start import right away", "Import sofort starten"), p.startImmediately)
                        option(L("Compare copies with the original", "Kopien mit Original vergleichen"), p.verifyCopies)
                        option(L("Eject the card afterwards", "Karte danach auswerfen"), p.ejectAfterCopy)
                        option(L("Delete originals afterwards", "Originale danach löschen"), p.deleteAfterCopy)
                        if p.wrappedValue.deleteAfterCopy {
                            Text(L("Only files with a verified copy are deleted, and only after your click. With backups, all of them have to be verified. This cannot be undone.", "Gelöscht werden nur Dateien mit geprüfter Kopie, und erst nach deinem Klick. Gibt es Backups, müssen alle geprüft sein. Das lässt sich nicht rückgängig machen.")).font(.lexend(13)).foregroundStyle(Theme.muted).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
                            Toggle(isOn: p.deleteInCloud) { Text(cloudChoice); Hint(cloudRule).fixedSize(horizontal: false, vertical: true) }.padding(.vertical, 14)
                            Line()
                        }
                    }
                    SelectionEditor(profile: p).id(id)
                }
            }
        }
        .confirmationDialog(L("Delete the template “\(p.wrappedValue.name)”?", "Vorlage „\(p.wrappedValue.name)“ löschen?"), isPresented: $deleting) {
            Button(L("Delete", "Löschen"), role: .destructive) { let old = id; model.drafts[old] = nil; model.profiles.removeAll { $0.id == old }; selected = nil }
        } message: { Text(L("Your recordings are not affected.", "Deine Aufnahmen sind davon nicht betroffen.")) }
    }

    private func save() {
        for (id, new) in model.drafts {
            guard let n = model.profiles.firstIndex(where: { $0.id == id }) else { continue }
            // One device can load only one template.
            for i in model.profiles.indices where i != n && !model.profiles[i].autoDevices.isDisjoint(with: new.autoDevices) && !new.autoDevices.isSubset(of: model.profiles[n].autoDevices) {
                model.profiles[i].autoDevices.subtract(new.autoDevices)
            }
            model.profiles[n] = new
        }
        model.drafts = [:]
    }

    private func duplicate(_ p: Profile) {
        var n = p
        n.id = UUID(); n.name += L(" copy", " Kopie"); n.autoDevices = []
        insert(n)
    }
    private func insert(_ p: Profile) { model.profiles.append(p); selected = p.id }

    private var sample: Sample { Sample() }

    private func example(_ p: Profile) -> String {
        p.main.project?.template.signs ?? (p.basePath.isEmpty ? L("Main folder", "Zielordner") : URL(fileURLWithPath: p.basePath).lastPathComponent)
    }

    // MARK: Name and devices

    private func general(_ p: Binding<Profile>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Heading(L("Template", "Vorlage"))
                Spacer()
                Button { deleting = true } label: { Label(L("Delete Template", "Vorlage löschen"), systemImage: "trash") }.buttonStyle(SideButton(height: 34)).disabled(model.profiles.count < 2)
                    .help(model.profiles.count < 2 ? L("One template has to stay.", "Eine Vorlage muss bleiben.") : "")
            }
            TextField("", text: p.name, prompt: Text(L("Name of the template", "Name der Vorlage")).foregroundStyle(Theme.muted)).accessibilityLabel(L("Name of the template", "Name der Vorlage")).field()
            Text(L("Load automatically for:", "Automatisch laden bei:")).font(.lexend(14)).foregroundStyle(Theme.muted)
            Flow(gap: 8) {
                ForEach(DeviceKind.allCases.filter { $0 != .unknown }) { d in
                    let on = p.wrappedValue.autoDevices.contains(d)
                    Button(d.title) { if on { p.wrappedValue.autoDevices.remove(d) } else { p.wrappedValue.autoDevices.insert(d) } }.buttonStyle(Chip(on: on)).fixedSize().accessibilityAddTraits(on ? .isSelected : [])
                }
                let standard = model.defaultProfile.id == id
                Button(L("Everything else", "Allem anderen")) { model.settings.defaultProfile = id }.buttonStyle(Chip(on: standard)).fixedSize().accessibilityAddTraits(standard ? .isSelected : [])
            }
        }
    }

    private func option(_ title: String, _ on: Binding<Bool>) -> some View {
        VStack(spacing: 0) { Toggle(title, isOn: on).frame(height: 55); Line() }
    }
}

/// Places views in lines like words.
struct Flow: Layout {
    var gap: CGFloat
    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { v in
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + gap; line = 0 }
            defer { x += s.width + gap; line = max(line, s.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: s)
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let f = frames(proposal.width ?? .infinity, subviews)
        return CGSize(width: f.map(\.maxX).max() ?? 0, height: f.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, frames(bounds.width, subviews)) { v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size)) }
    }
}
