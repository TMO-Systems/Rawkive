import Foundation

public struct HistoryEntry: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case copy, clean }
    public var id = UUID()
    public var date = Date()
    public var kind: Kind
    public var card: String
    public var profile: String
    public var project: String
    public var copied: Int
    public var alreadyThere: Int
    public var deleted: Int
    public var bytes: Int64
    public var folders: [String]
    public var failures: [FileFailure]
    public var cancelled: Bool
    /// How long it took, without pauses. Missing in older entries.
    public var seconds: Double?

    public init(kind: Kind, card: String, profile: String = "", project: String = "", copied: Int = 0, alreadyThere: Int = 0,
                deleted: Int = 0, bytes: Int64 = 0, folders: [String] = [], failures: [FileFailure] = [], cancelled: Bool = false, seconds: Double? = nil) {
        self.kind = kind; self.card = card; self.profile = profile; self.project = project; self.copied = copied
        self.alreadyThere = alreadyThere; self.deleted = deleted; self.bytes = bytes; self.folders = folders
        self.failures = failures; self.cancelled = cancelled; self.seconds = seconds
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public enum InsertAction: String, Codable, CaseIterable, Sendable { case panel, window, notification, copy, nothing }
    public var insertAction: InsertAction = .panel
    public var detectProfile = true
    public var customExtensions: [String: MediaCategory] = [:]
    public var defaultProfile: UUID?
    public var compareFolders: [String] = []
    /// True once the setup guide has been completed.
    public var onboarded = false
    /// False until the templates of the new design have been added once.
    public var hasTemplates = false
    public init() {}

    enum CodingKeys: String, CodingKey { case insertAction, detectProfile, customExtensions, defaultProfile, compareFolders, onboarded, hasTemplates }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        insertAction = try c.decodeIfPresent(InsertAction.self, forKey: .insertAction) ?? .panel
        detectProfile = try c.decodeIfPresent(Bool.self, forKey: .detectProfile) ?? true
        customExtensions = try c.decodeIfPresent([String: MediaCategory].self, forKey: .customExtensions) ?? [:]
        defaultProfile = try c.decodeIfPresent(UUID.self, forKey: .defaultProfile)
        compareFolders = try c.decodeIfPresent([String].self, forKey: .compareFolders) ?? []
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
        hasTemplates = try c.decodeIfPresent(Bool.self, forKey: .hasTemplates) ?? false
    }
}

/// Settings of this Mac alone. They are not part of the shared configuration.
public struct MacSettings: Codable, Equatable, Sendable {
    /// Without it, Rawkive in the background is only visible while it works on a card.
    public var menuBarIcon = true
    /// Stays in the Dock when no window is open.
    public var dockIcon = false
    /// Opening Rawkive shows no window. Opening it once more does.
    public var startHidden = false
    /// The app that opens finished projects.
    public var openWith: String?
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        menuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .menuBarIcon) ?? true
        dockIcon = try c.decodeIfPresent(Bool.self, forKey: .dockIcon) ?? false
        startHidden = try c.decodeIfPresent(Bool.self, forKey: .startHidden) ?? false
        openWith = try c.decodeIfPresent(String.self, forKey: .openWith)
    }
}

/// Plain JSON files in Application Support.
public struct Store: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public static var standard: Store {
        let base = ProcessInfo.processInfo.environment["RAWKIVE_DATA"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Rawkive")
        return Store(folder: base)
    }

    public func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        let url = folder.appendingPathComponent(name + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(type, from: data) { return value }
        // Keep an unreadable file aside instead of overwriting it.
        let aside = folder.appendingPathComponent("\(name)-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    /// Keeps a file as it was before a new version changes its format. Does nothing the second time.
    public func keepCopy(_ name: String, as copy: String, ifContains old: String) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".json")), data.range(of: Data(old.utf8)) != nil else { return }
        try? FileManager.default.copyItem(at: folder.appendingPathComponent(name + ".json"), to: folder.appendingPathComponent(copy + ".json"))
    }

    public func save<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)
    }
}
