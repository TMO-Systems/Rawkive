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

    public init(kind: Kind, card: String, profile: String = "", project: String = "", copied: Int = 0, alreadyThere: Int = 0,
                deleted: Int = 0, bytes: Int64 = 0, folders: [String] = [], failures: [FileFailure] = [], cancelled: Bool = false) {
        self.kind = kind; self.card = card; self.profile = profile; self.project = project; self.copied = copied
        self.alreadyThere = alreadyThere; self.deleted = deleted; self.bytes = bytes; self.folders = folders
        self.failures = failures; self.cancelled = cancelled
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
    public init() {}

    enum CodingKeys: String, CodingKey { case insertAction, detectProfile, customExtensions, defaultProfile, compareFolders, onboarded }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        insertAction = try c.decodeIfPresent(InsertAction.self, forKey: .insertAction) ?? .panel
        detectProfile = try c.decodeIfPresent(Bool.self, forKey: .detectProfile) ?? true
        customExtensions = try c.decodeIfPresent([String: MediaCategory].self, forKey: .customExtensions) ?? [:]
        defaultProfile = try c.decodeIfPresent(UUID.self, forKey: .defaultProfile)
        compareFolders = try c.decodeIfPresent([String].self, forKey: .compareFolders) ?? []
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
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

    public func save<T: Encodable>(_ value: T, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)
    }
}
