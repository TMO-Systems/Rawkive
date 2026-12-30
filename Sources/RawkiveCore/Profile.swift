import Foundation

public enum DestinationMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case single, perCategory, rules, perCard
    public var id: String { rawValue }
}

/// Building block for `[FolderNode].tree`.
public enum FolderLevel: String, Codable, CaseIterable, Sendable, Identifiable {
    case project, year, month, day, type, device
    public var id: String { rawValue }
}

/// Folder settings as versions up to 0.12 saved them.
private struct OldFolders: Decodable {
    enum Part: String, Decodable, CaseIterable { case date, project, camera }
    var levels: [FolderLevel]?
    var nameParts: Set<Part>?
    var projectName: [Part]?
    var typeFolders: [TypeFolder]?

    var tree: [FolderNode] {
        let parts = projectName ?? nameParts.map { all in Part.allCases.filter(all.contains) } ?? [.project]
        let name = parts.map { "{\($0.rawValue)}" }.joined(separator: "_")
        return .tree((levels ?? [.project, .type]).filter { $0 != .project || !parts.isEmpty }, projectName: name, folders: typeFolders ?? [])
    }
}

/// "Files of these kinds go into this subfolder." Building block for `[FolderNode].tree`.
public struct TypeFolder: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var categories: Set<MediaCategory>
    /// Extensions win over categories.
    public var extensions: [String]
    /// Created with every project, for work that comes later.
    public var staysEmpty: Bool { categories.isEmpty && extensions.isEmpty }
    public init(name: String, categories: Set<MediaCategory>, extensions: [String] = []) {
        self.name = name; self.categories = categories; self.extensions = extensions
    }
}

/// Where files go and how the folders there are built.
public struct Place: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    /// The kinds of files this applies to. Empty for the place that takes everything else.
    public var categories: Set<MediaCategory> = []
    /// Empty means: the same main folder as everything else.
    public var path = ""
    public var folders: [FolderNode] = []
    public init(categories: Set<MediaCategory> = [], path: String = "", folders: [FolderNode] = []) {
        self.categories = categories; self.path = path; self.folders = folders
    }

    enum CodingKeys: String, CodingKey { case id, categories, path, folders }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        categories = try c.decodeIfPresent(Set<MediaCategory>.self, forKey: .categories) ?? []
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        folders = try c.decodeIfPresent([FolderNode].self, forKey: .folders) ?? OldFolders(from: decoder).tree
    }

    /// The project folder is the first one with the project's name in it.
    public var project: FolderNode? { folders.path { $0.contains(.project) }?.last }
}

/// Another place that gets every file.
public struct BackupPlace: Codable, Hashable, Identifiable, Sendable {
    public enum Layout: String, Codable, CaseIterable, Sendable, Identifiable {
        /// The same folders and names as the project.
        case project
        /// Folders and names as on the card, in a folder for the project and the card.
        case card
        public var id: String { rawValue }
    }
    public var id = UUID()
    public var path: String
    public var layout = Layout.project
    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    public init(id: UUID = UUID(), path: String, layout: Layout = .project) { self.id = id; self.path = path; self.layout = layout }
}

public enum BackupOrder: String, Codable, CaseIterable, Sendable, Identifiable {
    /// The main place is complete and checked before the first backup starts.
    case mainFirst
    case together
    public var id: String { rawValue }
}

/// "DJI videos go to X." Nil means any. The first matching rule applies.
public struct DestinationRule: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var category: MediaCategory?
    public var device: DeviceKind?
    public var path: String
    public init(category: MediaCategory? = nil, device: DeviceKind? = nil, path: String = "") {
        self.category = category; self.device = device; self.path = path
    }
}

public struct Profile: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    /// Cards of these devices load this profile automatically.
    public var autoDevices: Set<DeviceKind> = []
    public var mode: DestinationMode = .single
    public var basePath = ""
    /// Every file is also written to each of these.
    public var backups: [BackupPlace] = []
    public var backupOrder = BackupOrder.mainFirst
    public var categoryPaths: [String: String] = [:]
    public var rules: [DestinationRule] = []
    public var cardPaths: [String: String] = [:]
    /// The folders below `basePath`.
    public var folders: [FolderNode] = []
    /// File types with a place of their own. The first one that covers a type applies.
    public var places: [Place] = []
    public var categories: Set<MediaCategory> = Set(MediaCategory.allCases)
    public var excludedExtensions: [String] = []
    /// Leaves out the small preview videos of the camera.
    public var skipPreviews = false
    /// Leaves out the small pictures that a camera makes for its own screen.
    public var skipThumbnails = false
    /// Skips files that are already in the main folder of the template.
    public var skipKnown = true
    /// Also skips files that were only copied to another place.
    public var skipAnywhere = false
    public var renameEnabled = false
    public var renamePattern = "{date}_{time}_{name}"
    public var deleteAfterCopy = false
    /// Originals also go if their copy is only in the cloud, where nobody can check it without a download.
    public var deleteInCloud = false
    /// Also deletes originals that were protected in the camera.
    public var deleteProtected = false
    /// Asks before every import that would delete protected originals.
    public var warnProtected = true
    public var ejectAfterCopy = true
    /// Reads every copy back and compares it. Deleting always does that.
    public var verifyCopies = true
    public var startImmediately = false
    /// How the main place is sorted. Like the card means: folders and names stay, and type folders, tabs and new names do not apply.
    public var layout = BackupPlace.Layout.project
    /// Every card gets a folder of its own in the project. Only matters if the main place looks like the card.
    public var cardFolder = true
    /// Also takes unknown files and those the camera makes for itself, wherever the card stays as it is.
    public var wholeCard = true
    public var days = DayChoice.all
    /// Only recordings that were protected in the camera.
    public var onlyProtected = false

    public init(name: String, folders: [FolderNode] = []) {
        self.name = name; self.folders = folders
    }

    enum CodingKeys: String, CodingKey {
        case id, name, autoDevices, mode, basePath, categoryPaths, rules, cardPaths, folders
        case categories, excludedExtensions, skipKnown, skipAnywhere, renameEnabled, renamePattern, deleteAfterCopy, deleteInCloud, ejectAfterCopy
        case places, verifyCopies, startImmediately, skipPreviews, skipThumbnails, backups, backupOrder
        case layout, cardFolder, wholeCard, days, onlyProtected, deleteProtected, warnProtected
    }
    /// Up to 0.20 there was one second copy.
    private enum OldKeys: String, CodingKey { case secondPath }

    /// Missing fields keep their defaults, so profiles from older versions stay readable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ current: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? current }
        id = try get(.id, id); name = try get(.name, name)
        autoDevices = try get(.autoDevices, autoDevices); mode = try get(.mode, mode)
        basePath = try get(.basePath, basePath); categoryPaths = try get(.categoryPaths, categoryPaths)
        rules = try get(.rules, rules); cardPaths = try get(.cardPaths, cardPaths)
        folders = try c.decodeIfPresent([FolderNode].self, forKey: .folders) ?? OldFolders(from: decoder).tree
        categories = try get(.categories, categories); excludedExtensions = try get(.excludedExtensions, excludedExtensions)
        skipKnown = try get(.skipKnown, skipKnown); renameEnabled = try get(.renameEnabled, renameEnabled)
        renamePattern = try get(.renamePattern, renamePattern)
        deleteAfterCopy = try get(.deleteAfterCopy, deleteAfterCopy); deleteInCloud = try get(.deleteInCloud, deleteInCloud); ejectAfterCopy = try get(.ejectAfterCopy, ejectAfterCopy)
        places = try get(.places, places); skipAnywhere = try get(.skipAnywhere, skipAnywhere)
        verifyCopies = try get(.verifyCopies, verifyCopies); startImmediately = try get(.startImmediately, startImmediately)
        skipPreviews = try get(.skipPreviews, skipPreviews)
        // Up to 0.21 one switch was for both.
        skipThumbnails = try get(.skipThumbnails, skipPreviews); backupOrder = try get(.backupOrder, backupOrder)
        layout = try get(.layout, layout); cardFolder = try get(.cardFolder, cardFolder); wholeCard = try get(.wholeCard, wholeCard)
        days = try get(.days, days); onlyProtected = try get(.onlyProtected, onlyProtected)
        deleteProtected = try get(.deleteProtected, deleteProtected); warnProtected = try get(.warnProtected, warnProtected)
        if let all = try c.decodeIfPresent([BackupPlace].self, forKey: .backups) { backups = all }
        else if let old = try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(String.self, forKey: .secondPath), !old.isEmpty {
            // The same file has to give the same template every time it is read.
            backups = [BackupPlace(id: id, path: old)]
        }
        if mode == .perCategory {
            // Older versions had one path per type, all with the same subfolders.
            for category in MediaCategory.allCases {
                guard let path = categoryPaths[category.rawValue], !path.isEmpty, !places.contains(where: { $0.categories.contains(category) }) else { continue }
                var p = main
                p.id = folders.first?.id ?? id; p.categories = [category]; p.path = path
                places.append(p)
            }
            mode = .single; categoryPaths = [:]
        }
    }

    /// Every folder that recordings can go to.
    public var destinations: [String] {
        ([basePath] + backups.map(\.path) + places.map(\.path) + rules.map(\.path) + cardPaths.values + categoryPaths.values).filter { !$0.isEmpty }
    }

    /// The place for everything that has none of its own.
    public var main: Place {
        get {
            var p = Place()
            p.id = id; p.path = basePath; p.folders = folders
            return p
        }
        set { basePath = newValue.path; folders = newValue.folders }
    }

    public func place(for category: MediaCategory) -> Place { layout == .card ? main : places.first { $0.categories.contains(category) } ?? main }

    public func includes(_ file: MediaFile) -> Bool {
        if file.isExtra { return !excludedExtensions.contains(file.ext) }
        return categories.contains(file.category) && !excludedExtensions.contains(file.ext) && !(skipPreviews && file.isProxy) && !(skipThumbnails && file.isThumbnail)
    }

    /// The type whose place takes files that belong to no recording, such as the list of clips on a Sony card.
    /// Without a project in the main place they follow the recordings, so they do not pile up outside of all projects.
    func strayGuide(_ contents: CardContents) -> MediaCategory {
        if layout == .card { return .sidecar }
        if !basePath.isEmpty, main.project != nil || main.folders.path(\.takesRest) != nil { return .sidecar }
        let found = MediaCategory.recordings.filter { c in contents.groups.contains { $0.files.contains { $0.category == c && includes($0) } } }
        return found.first { place(for: $0).project != nil } ?? (basePath.isEmpty ? found.first : nil) ?? .sidecar
    }

    /// The main folder for a file, before subfolders. Nil if none is set.
    public func root(for category: MediaCategory, device: DeviceKind, cardID: String) -> URL? {
        // A card that stays as it is cannot be split by type.
        let whole = layout == .card
        let own = whole ? "" : places.first { $0.categories.contains(category) }?.path ?? ""
        if !own.isEmpty { return URL(fileURLWithPath: own, isDirectory: true) }
        var path = ""
        switch mode {
        case .single: break
        case .perCategory: path = categoryPaths[category.rawValue] ?? ""
        case .rules:
            path = rules.first {
                !$0.path.isEmpty && ($0.category == nil || !whole && $0.category == category) && ($0.device == nil || $0.device == device)
            }?.path ?? ""
        case .perCard: path = cardPaths[cardID] ?? ""
        }
        if path.isEmpty { path = basePath }
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }
}
