import Foundation

public struct PlannedFile: Sendable {
    public let file: MediaFile
    public internal(set) var folder: URL
    public var stem: String
    /// The kind of recording that decided about the folder.
    public var kind: MediaCategory = .sidecar
    /// The folders of the template that lead to this file.
    public var route: [UUID] = []
    /// What the folder is called in lists, below the project. Nil if no folder was made for this type.
    public var typeFolder: String?
    /// The project folder, or the main folder if there is no project.
    public var home: URL?
    /// The main folder this file is sorted into.
    public var root: URL?
    public var backups: [BackupPlace] = []
    /// For backups that look like the card: the folder of this card in there, by the identifier of the backup.
    var cardFolders: [UUID: URL] = [:]
    /// The main place looks like the card.
    var isLikeCard = false

    /// The folder in a backup.
    public func folder(in backup: BackupPlace) -> URL {
        guard backup.layout == .card else { return Self.mirror(folder, from: root, to: backup.url) }
        let below = (file.relativePath as NSString).deletingLastPathComponent, home = home(in: backup)
        return below.isEmpty ? home : home.appendingPathComponent(below, isDirectory: true)
    }

    /// The project folder in a backup, or the folder of the card.
    public func home(in backup: BackupPlace) -> URL {
        backup.layout == .card ? cardFolders[backup.id] ?? backup.url : Self.mirror(home ?? folder, from: root, to: backup.url)
    }

    /// The same subfolder below another main folder.
    static func mirror(_ folder: URL, from root: URL?, to other: URL) -> URL {
        guard let root, folder.path.hasPrefix(root.path + "/") else { return other }
        return other.appendingPathComponent(String(folder.path.dropFirst(root.path.count + 1)), isDirectory: true)
    }

    /// The name in a backup.
    /// - Parameter first: the copy in the main place, if there is one. The backup gets the same folder and name, whatever the project is called now.
    func url(in backup: BackupPlace, suffix: Int, like first: URL? = nil) -> URL {
        var copy = self
        copy.folder = folder(in: backup)
        if backup.layout == .card { copy.stem = file.stem }
        else if let first = first?.canonical, let root = root?.canonical, first.path.hasPrefix(root.path + "/") {
            copy.folder = Self.mirror(first.deletingLastPathComponent(), from: root, to: backup.url)
            copy.stem = first.deletingPathExtension().lastPathComponent
        }
        return copy.url(suffix: suffix)
    }

    public func url(suffix: Int) -> URL {
        let name = suffix < 2 ? stem : "\(stem)_\(suffix)"
        let ext = file.url.pathExtension
        return folder.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
    }
}

public struct PlannedGroup: Sendable {
    public let group: MediaGroup
    public internal(set) var files: [PlannedFile]
}

public enum PlanError: Error, Equatable { case noDestination(MediaCategory), destinationOnCard, notConnected(String), protected(String), backupNotConnected(String), backupOverlaps }

public struct PathPlanner: Sendable {
    public var profile: Profile
    public var project: String
    public var device: DeviceKind
    public var cardID: String
    public var fallbackDeviceName: String
    /// An existing project folder. It is used as it is, without date or camera.
    public var existingFolder: String?
    public var today = Date()
    /// What the folder of this card is called in backups that look like the card.
    public var cardName = ""
    private let numbering: Numbering

    public init(profile: Profile, project: String, device: DeviceKind, cardID: String, fallbackDeviceName: String, listing: FolderListing = FolderListing()) {
        numbering = Numbering(listing)
        self.profile = profile; self.project = project; self.device = device
        self.cardID = cardID; self.fallbackDeviceName = fallbackDeviceName
    }

    /// The name of the project folder. Nil if there is none.
    public func projectFolder(_ place: Place) -> String? { place.project.flatMap { name($0, in: place, date: today, camera: nil, inside: nil) } }

    /// The real name of a folder. Nil if nothing is left of it, for example without a project name.
    /// - Parameter parent: where numbers continue. Without it they start from the beginning.
    public func name(_ node: FolderNode, in place: Place, date: Date, camera: String?, inside parent: URL?) -> String? {
        if let existingFolder, node.id == place.project?.id { return Self.clean(existingFolder) }
        return numbering.name(node.template, in: parent) { token in
            switch FolderToken(token) {
            case .project: Self.clean(project)
            case .date: Self.format(today, "yyyy-MM-dd")
            case .year: Self.format(date, "yyyy")
            case .month: Self.format(date, "yyyy-MM")
            case .day: Self.format(date, "yyyy-MM-dd")
            case .camera: Self.clean(camera ?? fallbackDeviceName)
            case .counter, nil: nil
            }
        }
    }

    private func url(_ nodes: [FolderNode], _ place: Place, _ group: MediaGroup, from root: URL) -> URL {
        url(nodes, in: place, date: group.date, camera: group.camera, from: root)
    }

    public func url(_ nodes: [FolderNode], in place: Place, date: Date, camera: String?, from root: URL) -> URL {
        nodes.reduce(root) { parent, n in name(n, in: place, date: date, camera: camera, inside: parent).map { parent.appendingPathComponent($0, isDirectory: true) } ?? parent }
    }

    /// The folders a file goes through. Empty means the main folder. That only happens without a project, or the files of all projects would pile up there.
    static func route(_ folders: [FolderNode], category: MediaCategory, ext: String, own: String) -> [FolderNode] {
        // An extension may still send a sidecar somewhere else on purpose.
        folders.path { $0.extensions.contains(own) } ?? folders.path { $0.extensions.contains(ext) }
            ?? folders.path { $0.categories.contains(category) } ?? folders.path(\.takesRest) ?? folders.path { $0.contains(.project) } ?? []
    }

    /// Folders of the template that stay empty, for every place files are sorted into.
    /// - Parameter backup: the same folders in a backup. None if it looks like the card.
    public func emptyFolders(_ plan: [PlannedGroup], in backup: BackupPlace? = nil) -> [URL] {
        if backup?.layout == .card || profile.layout == .card { return [] }
        var seen = Set<URL>(), result: [URL] = []
        for planned in plan {
            for item in planned.files where item.file.category != .sidecar {
                let place = profile.place(for: item.kind)
                guard let root = profile.root(for: item.kind, device: device, cardID: cardID) else { continue }
                for (node, _) in place.folders.flat() where node.staysEmpty {
                    guard let path = place.folders.path({ $0.id == node.id }), name(node, in: place, date: planned.group.date, camera: planned.group.camera, inside: nil) != nil else { continue }
                    let folder = url(path, place, planned.group, from: root)
                    guard seen.insert(folder).inserted else { continue }
                    result.append(backup.map { PlannedFile.mirror(folder, from: root, to: $0.url) } ?? folder)
                }
            }
        }
        return result
    }

    /// The drive a folder is on, if that drive is not connected.
    public static func missingVolume(_ root: URL) -> String? {
        let parts = root.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes", !FileManager.default.fileExists(atPath: "/Volumes/" + parts[2]) else { return nil }
        return parts[2]
    }

    /// Folders of the system and of other apps. Files there could be run or break something.
    public static func isProtected(_ root: URL, home: String = NSHomeDirectory()) -> Bool {
        let path = root.canonical.path + "/"
        func inside(_ folder: String) -> Bool { path.lowercased().hasPrefix(folder.lowercased() + "/") }
        if ["/System", "/Library", "/Applications", "/usr", "/bin", "/sbin", "/opt", "/private/etc"].contains(where: inside) { return true }
        // Cloud drives are in the library folder, too.
        if inside(home + "/Library") { return !inside(home + "/Library/CloudStorage") && !inside(home + "/Library/Mobile Documents") }
        return inside(home) && path.dropFirst(home.count + 1).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    public func plan(_ contents: CardContents) throws -> [PlannedGroup] {
        var checked = Set<String>(), real: [String: String] = [:]
        let card = contents.root.canonical.path
        let backups = profile.backups.filter { !$0.path.isEmpty }
        // Otherwise one copy would be taken for the other.
        var apart: [String] = []
        func overlaps(_ path: String) -> Bool { apart.contains { $0.hasPrefix(path) || path.hasPrefix($0) } }
        for b in backups {
            if let drive = Self.missingVolume(b.url) { throw PlanError.backupNotConnected(drive) }
            if Self.isProtected(b.url) { throw PlanError.protected(b.path) }
            let path = b.url.canonical.path.lowercased() + "/"
            if path.hasPrefix(card.lowercased() + "/") { throw PlanError.destinationOnCard }
            if overlaps(path) { throw PlanError.backupOverlaps }
            apart.append(path)
        }
        var result: [PlannedGroup] = []
        var number = 0
        let whole = profile.layout == .card, all = contents.groups.filter { !$0.primaries.isEmpty }.flatMap(\.files).filter(profile.includes)
        var cardRoots: [String: (home: URL, folder: URL)] = [:]
        let stray = profile.strayGuide(contents), first = contents.groups.first { !$0.primaries.filter(profile.includes).isEmpty }
        for group in contents.groups {
            let files = group.files.filter(profile.includes)
            guard let lead = group.lead, !files.isEmpty else { continue }
            number += 1
            var planned: [PlannedFile] = []
            for file in files {
                // Sidecar files stay next to the recording they belong to.
                let guide = file.category == .sidecar ? lead : file, isStray = guide.category == .sidecar, kind = isStray ? stray : guide.category
                guard let root = profile.root(for: kind, device: device, cardID: cardID) else {
                    throw PlanError.noDestination(kind)
                }
                if checked.insert(root.path).inserted {
                    if let drive = Self.missingVolume(root) { throw PlanError.notConnected(drive) }
                    if Self.isProtected(root) { throw PlanError.protected(root.path) }
                    if overlaps(root.canonical.path.lowercased() + "/") { throw PlanError.backupOverlaps }
                }
                let place = profile.place(for: kind)
                let route = whole ? place.folders.path { $0.contains(.project) } ?? [] : Self.route(place.folders, category: guide.category, ext: guide.ext, own: file.ext)
                // The project may be sorted by the date of the recordings, so a stray file goes by them.
                var dated = group
                if isStray || whole, place.project != nil, let first { dated.date = first.date; dated.camera = first.camera }
                var folder = url(route, place, dated, from: root)
                if whole {
                    let there = cardRoots[root.path] ?? (folder, cardFolder(in: folder, all))
                    cardRoots[root.path] = there
                    folder = there.folder
                    let below = (file.relativePath as NSString).deletingLastPathComponent
                    if !below.isEmpty { folder.appendPathComponent(below, isDirectory: true) }
                } else if let set = group.set { folder.appendPathComponent(set, isDirectory: true) }
                let home = route.firstIndex { $0.id == place.project?.id }.map { url(Array(route[...$0]), place, dated, from: root) } ?? root
                // Asking once per folder is enough.
                let target = real[folder.path] ?? folder.canonical.path
                real[folder.path] = target
                if target == card || target.hasPrefix(card + "/") { throw PlanError.destinationOnCard }
                // A link inside the location could lead somewhere else.
                if checked.insert(folder.path).inserted, Self.isProtected(folder) { throw PlanError.protected(folder.path) }
                planned.append(PlannedFile(file: file, folder: folder, stem: stem(for: file, group: group, number: number), kind: kind,
                                           route: route.map(\.id), typeFolder: whole ? file.relativePath.split(separator: "/").dropLast().first.map(String.init) : label(route, place, dated, root),
                                           home: home, root: root, backups: backups, isLikeCard: whole))
            }
            // If renaming would give two parts the same name, this group keeps its original names.
            if Set(planned.map { $0.url(suffix: 0).path.lowercased() }).count < planned.count {
                for i in planned.indices { planned[i].stem = planned[i].file.stem }
            }
            // Sony keeps clips of the same name in several folders. Each needs a name of its own.
            var taken = Set<String>()
            for i in planned.indices {
                let stem = planned[i].stem
                var n = 2
                while !taken.insert(planned[i].url(suffix: 0).path.lowercased()).inserted {
                    planned[i].stem = "\(stem)-\(n)"
                    n += 1
                }
            }
            result.append(PlannedGroup(group: group, files: planned))
        }
        let folders = cardFolders(result, backups)
        for b in backups {
            for g in result.indices {
                for f in result[g].files.indices {
                    result[g].files[f].cardFolders = folders
                    let copy = result[g].files[f].folder(in: b)
                    if checked.insert(copy.path).inserted, Self.isProtected(copy) { throw PlanError.protected(copy.path) }
                }
            }
        }
        return result
    }

    /// Files of the camera itself for backups that look like the card, if the main place does not take them. The first of these backups is the main place of this plan.
    /// - Parameter plan: the import they belong to.
    public func extras(_ contents: CardContents, for plan: [PlannedGroup]) -> [PlannedGroup] {
        guard profile.layout == .project, profile.wholeCard, let folders = plan.first?.files.first?.cardFolders else { return [] }
        let backups = profile.backups.filter { folders[$0.id] != nil }
        guard let main = backups.first, let home = folders[main.id] else { return [] }
        return contents.extras.filter(profile.includes).map { file in
            var item = PlannedFile(file: file, folder: home, stem: file.stem, home: home, root: main.url, backups: Array(backups.dropFirst()), cardFolders: folders, isLikeCard: true)
            item.folder = item.folder(in: main)
            return PlannedGroup(group: MediaGroup(key: file.groupKey, files: [file], date: file.modified, camera: contents.model), files: [item])
        }
    }

    /// Where a card goes that stays as it is. Without a folder of its own it only gets one if its files do not fit to those of another card.
    private func cardFolder(in project: URL, _ files: [MediaFile]) -> URL {
        func fits(_ folder: URL) -> Bool {
            guard FileManager.default.fileExists(atPath: folder.path) else { return true }
            return files.allSatisfy { file in
                guard let there = FileStamp(folder.appendingPathComponent(file.relativePath)) else { return true }
                return there.size == file.size && KnownCopies.sameTime(Int(file.modified.timeIntervalSince1970), there.modifiedSeconds, exact: false)
            }
        }
        if !profile.cardFolder, fits(project) { return project }
        let card = cardTitle
        var folder = project.appendingPathComponent(card, isDirectory: true), n = 2
        while !fits(folder), n < 1000 { folder = project.appendingPathComponent("\(card) \(n)", isDirectory: true); n += 1 }
        return folder
    }
    /// What the folder of this card is called.
    public var cardTitle: String { Self.clean(cardName) ?? Self.clean(fallbackDeviceName) ?? "Card" }

    /// One folder per project and card. A card whose files do not fit to the ones already there gets a new one, so all names stay as they are.
    private func cardFolders(_ plan: [PlannedGroup], _ backups: [BackupPlace]) -> [UUID: URL] {
        let all = plan.flatMap(\.files)
        let project = all.first { $0.home != nil && $0.home != $0.root }?.home?.lastPathComponent ?? Self.format(today, "yyyy-MM-dd")
        // The camera changes files that belong to no recording, such as its list of clips. They must not split a card.
        let recordings = plan.filter { !$0.group.primaries.isEmpty }.flatMap(\.files).map(\.file)
        var one = self
        one.profile.cardFolder = true
        var result: [UUID: URL] = [:]
        for b in backups where b.layout == .card {
            result[b.id] = one.cardFolder(in: b.url.appendingPathComponent(project, isDirectory: true), recordings)
        }
        return result
    }

    /// The way from the project to a folder made for a file type. Folders by day are left out, they would make a long list.
    private func label(_ route: [FolderNode], _ place: Place, _ group: MediaGroup, _ root: URL) -> String? {
        guard route.last?.hasTypes == true else { return nil }
        let dates: [FolderToken] = [.year, .month, .day, .project]
        let names = route.indices.compactMap { i in dates.contains { route[i].contains($0) } ? nil : name(route[i], in: place, date: group.date, camera: group.camera, inside: url(Array(route[..<i]), place, group, from: root)) }
        return names.isEmpty ? nil : names.joined(separator: " › ")
    }

    public static let fileTokens: Set<String> = ["date", "time", "camera", "project", "name", "number"]

    func stem(for file: MediaFile, group: MediaGroup, number: Int) -> String {
        // Insta360 and DJI software finds the parts of a 360° recording by their original names.
        guard profile.renameEnabled, profile.layout == .project, !group.isSpherical, let lead = group.lead else { return file.stem }
        let name = NameTemplate(profile.renamePattern, known: Self.fileTokens).render { token in
            switch token {
            case "date": Self.format(group.date, "yyyy-MM-dd")
            case "time": Self.format(group.date, "HHmmss")
            case "camera": group.camera ?? fallbackDeviceName
            case "project": project
            case "name": lead.stem
            default: String(format: "%04d", number)
            }
        }
        guard var base = Self.clean(name) else { return file.stem }
        // Sony's C0001M01.XML keeps its "M01" so it stays distinct from the clip.
        if file.stem.count > lead.stem.count, file.stem.hasPrefix(lead.stem) { base += file.stem.dropFirst(lead.stem.count) }
        return base
    }

    private static let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
    /// Turns typed text into one safe folder or file name. Nil if nothing is left.
    public static func clean(_ text: String) -> String? {
        var s = text.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") || s.hasSuffix(" ") { s.removeLast() }
        while s.utf8.count > 180 { s.removeLast() }
        // macOS would take a folder called "Name.app" for a program.
        if let dot = s.lastIndex(of: "."), FileTypes.programs.contains(s[s.index(after: dot)...].lowercased()) { s.replaceSubrange(dot...dot, with: "-") }
        return s.isEmpty ? nil : s
    }

    /// Making a formatter takes long, and a card can have thousands of files.
    private static let formatters: [String: DateFormatter] = Dictionary(uniqueKeysWithValues: ["yyyy", "yyyy-MM", "yyyy-MM-dd", "HHmmss"].map { ($0, formatter($0)) })
    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = pattern
        return f
    }
    static func format(_ date: Date, _ pattern: String) -> String { (formatters[pattern] ?? formatter(pattern)).string(from: date) }
}
