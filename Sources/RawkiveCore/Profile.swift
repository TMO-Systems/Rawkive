import Foundation

public enum DestinationMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case single, perCategory, rules, perCard
    public var id: String { rawValue }
}

public enum FolderLevel: String, Codable, CaseIterable, Sendable, Identifiable {
    case project, year, month, day, type, device
    public var id: String { rawValue }
}

/// "Files of these kinds go into this subfolder."
public struct TypeFolder: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var categories: Set<MediaCategory>
    /// Extensions win over categories.
    public var extensions: [String]
    public init(name: String, categories: Set<MediaCategory>, extensions: [String] = []) {
        self.name = name; self.categories = categories; self.extensions = extensions
    }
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
    public var categoryPaths: [String: String] = [:]
    public var rules: [DestinationRule] = []
    public var cardPaths: [String: String] = [:]
    public var levels: [FolderLevel] = [.project, .type]
    public var typeFolders: [TypeFolder] = []
    public var categories: Set<MediaCategory> = Set(MediaCategory.allCases)
    public var excludedExtensions: [String] = []
    public var skipKnown = true
    public var renameEnabled = false
    public var renamePattern = "{date}_{time}_{name}"
    public var deleteAfterCopy = false
    public var ejectAfterCopy = true

    public init(name: String, typeFolders: [TypeFolder] = []) {
        self.name = name; self.typeFolders = typeFolders
    }

    enum CodingKeys: String, CodingKey {
        case id, name, autoDevices, mode, basePath, categoryPaths, rules, cardPaths, levels, typeFolders
        case categories, excludedExtensions, skipKnown, renameEnabled, renamePattern, deleteAfterCopy, ejectAfterCopy
    }

    /// Missing fields keep their defaults, so profiles from older versions stay readable.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ current: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? current }
        id = try get(.id, id); name = try get(.name, name)
        autoDevices = try get(.autoDevices, autoDevices); mode = try get(.mode, mode)
        basePath = try get(.basePath, basePath); categoryPaths = try get(.categoryPaths, categoryPaths)
        rules = try get(.rules, rules); cardPaths = try get(.cardPaths, cardPaths)
        levels = try get(.levels, levels); typeFolders = try get(.typeFolders, typeFolders)
        categories = try get(.categories, categories); excludedExtensions = try get(.excludedExtensions, excludedExtensions)
        skipKnown = try get(.skipKnown, skipKnown); renameEnabled = try get(.renameEnabled, renameEnabled)
        renamePattern = try get(.renamePattern, renamePattern)
        deleteAfterCopy = try get(.deleteAfterCopy, deleteAfterCopy); ejectAfterCopy = try get(.ejectAfterCopy, ejectAfterCopy)
    }

    public func includes(_ file: MediaFile) -> Bool {
        categories.contains(file.category) && !excludedExtensions.contains(file.ext)
    }

    /// The main folder for a file, before subfolders. Nil if none is set.
    public func root(for category: MediaCategory, device: DeviceKind, cardID: String) -> URL? {
        var path = ""
        switch mode {
        case .single: break
        case .perCategory: path = categoryPaths[category.rawValue] ?? ""
        case .rules:
            path = rules.first {
                !$0.path.isEmpty && ($0.category == nil || $0.category == category) && ($0.device == nil || $0.device == device)
            }?.path ?? ""
        case .perCard: path = cardPaths[cardID] ?? ""
        }
        if path.isEmpty { path = basePath }
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }
}
