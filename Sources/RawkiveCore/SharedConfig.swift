import Foundation

/// Templates and settings in one file, so they can be backed up and used on several Macs.
public struct SharedConfig: Codable, Equatable, Sendable {
    /// Suggested name. The user can choose any other.
    public static let fileName = "Rawkive-Config.json"
    /// 2: folders are a tree. 3: numbered folders. 4: recorders and second copies. 5: any number of backups. 6: parts of a card, and cards that stay as they are.
    static let currentVersion = 6

    public var version = SharedConfig.currentVersion
    public var settings: AppSettings
    public var profiles: [Profile]

    /// Paths in the home folder are stored as "~", because user names differ between Macs.
    public init(settings: AppSettings, profiles: [Profile], home: String = NSHomeDirectory()) {
        self.settings = settings; self.profiles = profiles
        // Every Mac has its own setup.
        self.settings.onboarded = true; self.settings.hasTemplates = true
        mapPaths { $0 == home ? "~" : $0.hasPrefix(home + "/") ? "~" + $0.dropFirst(home.count) : $0 }
    }

    /// Older files are converted while reading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = try c.decode(AppSettings.self, forKey: .settings)
        profiles = try c.decode([Profile].self, forKey: .profiles)
    }

    /// The same configuration with the paths of this Mac.
    public func local(home: String = NSHomeDirectory()) -> SharedConfig {
        var c = self
        c.mapPaths { $0 == "~" ? home : $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 }
        return c
    }

    private mutating func mapPaths(_ f: (String) -> String) {
        settings.compareFolders = settings.compareFolders.map(f)
        for i in profiles.indices {
            profiles[i].basePath = f(profiles[i].basePath)
            for n in profiles[i].backups.indices { profiles[i].backups[n].path = f(profiles[i].backups[n].path) }
            profiles[i].categoryPaths = profiles[i].categoryPaths.mapValues(f)
            profiles[i].cardPaths = profiles[i].cardPaths.mapValues(f)
            for n in profiles[i].rules.indices { profiles[i].rules[n].path = f(profiles[i].rules[n].path) }
            for n in profiles[i].places.indices { profiles[i].places[n].path = f(profiles[i].places[n].path) }
        }
    }

    /// Joins changes from two Macs. `base` is what both had in common.
    /// If both changed the same template, this Mac's version stays and the other one is kept as a copy.
    public static func merge(base: SharedConfig, mine: SharedConfig, theirs: SharedConfig, copyName: (String) -> String) -> SharedConfig {
        if mine == base || mine == theirs { return theirs }
        if theirs == base { return mine }
        var result = mine
        func pick<T: Equatable>(_ key: WritableKeyPath<AppSettings, T>) {
            if mine.settings[keyPath: key] == base.settings[keyPath: key] { result.settings[keyPath: key] = theirs.settings[keyPath: key] }
        }
        pick(\.insertAction); pick(\.detectProfile); pick(\.customExtensions); pick(\.defaultProfile); pick(\.compareFolders)

        func find(_ c: SharedConfig, _ id: UUID) -> Profile? { c.profiles.first { $0.id == id } }
        var joined: [Profile] = []
        for p in mine.profiles {
            let old = find(base, p.id)
            guard let other = find(theirs, p.id) else {
                // Deleted over there. It stays only if it was changed here.
                if old != p { joined.append(p) }
                continue
            }
            if p == other || old == other { joined.append(p) }
            else if old == p { joined.append(other) }
            else {
                var copy = other
                copy.id = UUID(); copy.name = copyName(other.name); copy.autoDevices = []
                joined += [p, copy]
            }
        }
        for other in theirs.profiles where find(mine, other.id) == nil && find(base, other.id) != other { joined.append(other) }
        if !joined.isEmpty { result.profiles = joined }
        return result
    }

    /// Changes that decide about the safety of recordings. A shared file must not make them unnoticed.
    public enum Risk: Equatable, Sendable {
        case deletesProtected(template: String), noWarning(template: String), partial(template: String), destination(template: String, path: String), backup(template: String, path: String), deletes(template: String), deletesInCloud(template: String), starts(template: String), unchecked(template: String), noBackup(template: String, path: String), leavesOut(template: String, types: String), copiesRightAway
    }

    public static func risks(from mine: SharedConfig, to new: SharedConfig) -> [Risk] {
        let known = Set(mine.profiles.flatMap(\.destinations))
        var result: [Risk] = []
        // A template with backups could be replaced by one without them that only has the same name.
        let lost = mine.profiles.filter { m in !new.profiles.contains { $0.id == m.id } }.flatMap(\.backups).map(\.path)
        for p in new.profiles {
            let old = mine.profiles.first { $0.id == p.id }
            var seen = known
            for path in p.destinations where seen.insert(path).inserted { result.append(p.backups.contains { $0.path == path } ? .backup(template: p.name, path: path) : .destination(template: p.name, path: path)) }
            if p.deleteAfterCopy, old?.deleteAfterCopy != true { result.append(.deletes(template: p.name)) }
            if p.deleteInCloud, old?.deleteInCloud != true { result.append(.deletesInCloud(template: p.name)) }
            if p.isPartial, old.map({ $0.days != p.days || $0.onlyProtected != p.onlyProtected }) ?? true { result.append(.partial(template: p.name)) }
            if p.deleteProtected, old?.deleteProtected != true { result.append(.deletesProtected(template: p.name)) }
            if p.deleteProtected, !p.warnProtected, old.map({ $0.warnProtected || !$0.deleteProtected }) ?? true { result.append(.noWarning(template: p.name)) }
            if p.startImmediately, old?.startImmediately != true { result.append(.starts(template: p.name)) }
            if !p.verifyCopies, old?.verifyCopies != false { result.append(.unchecked(template: p.name)) }
            var kept = Set(p.backups.map(\.path))
            for path in old.map({ $0.backups.map(\.path) }) ?? lost where !path.isEmpty && kept.insert(path).inserted { result.append(.noBackup(template: p.name, path: path)) }
            if let old {
                let types = old.categories.subtracting(p.categories).map(\.rawValue) + p.excludedExtensions.filter { !old.excludedExtensions.contains($0) }
                if !types.isEmpty { result.append(.leavesOut(template: p.name, types: types.sorted().joined(separator: ", "))) }
            }
        }
        if new.settings.insertAction == .copy, mine.settings.insertAction != .copy { result.append(.copiesRightAway) }
        // What deletes comes first.
        func weight(_ r: Risk) -> Int { switch r { case .deletes, .deletesInCloud, .deletesProtected, .noWarning: 0; case .unchecked, .noBackup, .leavesOut, .partial: 1; default: 2 } }
        return result.enumerated().sorted { (weight($0.element), $0.offset) < (weight($1.element), $1.offset) }.map(\.element)
    }

    public enum FileError: Error, Equatable { case folderMissing, unreadable, newerVersion }

    /// Nil if there is no file yet. A file that cannot be understood is an error, so it is never overwritten.
    public static func read(_ url: URL) throws -> SharedConfig? {
        var isFolder: ObjCBool = false
        let folder = url.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw FileError.folderMissing }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var data: Data?, problem: NSError?
        // Waits until a cloud service has finished with the file, and downloads it if needed.
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) {
            // Real files have a few kilobytes.
            guard let size = FileStamp($0.canonical)?.size, size < 5_000_000 else { return }
            data = try? Data(contentsOf: $0)
        }
        guard let data else { throw FileError.unreadable }
        struct Header: Decodable { let version: Int }
        if let h = try? JSONDecoder().decode(Header.self, from: data), h.version > currentVersion { throw FileError.newerVersion }
        guard let config = try? JSONDecoder().decode(SharedConfig.self, from: data), !config.profiles.isEmpty else { throw FileError.unreadable }
        return config
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        var problem: NSError?, failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &problem) { url in
            do { try data.write(to: url, options: .atomic) } catch { failure = error }
        }
        if let e = failure ?? problem { throw e }
    }
}
