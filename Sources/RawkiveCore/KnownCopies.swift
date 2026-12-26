import Foundation

/// Finds out which files of a card are already in the folders of a template.
public enum KnownCopies {
    /// Files below a folder with the same name, size and time as a file on the card, by `MediaFile.ledgerKey`.
    /// Several can match, for example from two cameras of the same model.
    public static func search(_ root: URL, for files: [MediaFile], card: URL, cancel: CancelToken) throws -> [String: [String]] {
        let names = Set(files.map { $0.name.lowercased() }), keys = Dictionary(grouping: files) { "\($0.name.lowercased())|\($0.size)" }.mapValues { Array(Set($0.map { Int($0.modified.timeIntervalSince1970) })) }, card = card.canonical.path
        var found: [String: [String]] = [:]
        let walker = FileManager.default.enumerator(at: root.canonical, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) { _, _ in true }
        while let url = walker?.nextObject() as? URL {
            try cancel.check()
            if url.path == card { walker?.skipDescendants(); continue }
            let name = url.lastPathComponent.lowercased()
            guard names.contains(name), let s = FileStamp(url) else { continue }
            for time in keys["\(name)|\(s.size)"] ?? [] where sameTime(time, s.modifiedSeconds, exact: FileIO.isDataless(url)) { found["\(name)|\(s.size)|\(time)", default: []].append(url.path) }
        }
        return found
    }

    /// FAT keeps every second second, and cards store local time: after a clock change or a flight all times move by whole quarter hours.
    /// Samples of the contents are compared afterwards. Cloud files have none, so they need the same time.
    static func sameTime(_ a: Int, _ b: Int, exact: Bool) -> Bool {
        let d = abs(a - b)
        return d <= 1 || !exact && d <= 26 * 3600 && min(d % 900, 900 - d % 900) <= 1
    }

    /// The main folders that files of this card go to.
    public static func roots(_ contents: CardContents, _ profile: Profile, cardID: String) -> [URL] {
        var seen = Set<String>()
        return MediaCategory.allCases.filter { c in contents.files.contains { $0.category == c } }
            .compactMap { profile.root(for: $0, device: contents.device, cardID: cardID) }.appending(profile.second).filter { seen.insert($0.path).inserted }
    }

    /// Existing copies that this template skips, by `MediaFile.id`.
    /// Name, size and time have to match, and samples of the contents.
    /// - Parameter second: looks for the second copies instead of the first ones.
    /// - Parameter ledger: every earlier copy, also under another name.
    /// - Parameter found: results of `search` by the path of the main folder.
    public static func skipped(_ contents: CardContents, _ profile: Profile, cardID: String, second: Bool = false, ledger: [String: [String]], found: [String: [String: [String]]], samples: SampleCache = SampleCache(), cancel: CancelToken = CancelToken()) throws -> [String: String] {
        guard profile.skipKnown else { return [:] }
        var result: [String: String] = [:]
        let engine = CopyEngine()
        var real: [String: String] = [:]
        let other = profile.second.map { $0.canonical.path + "/" }
        for group in contents.groups {
            guard let lead = group.lead else { continue }
            for file in group.files where profile.includes(file) {
                let guide = file.category == .sidecar ? lead : file
                guard let root = second ? profile.second : profile.root(for: guide.category, device: contents.device, cardID: cardID) else { continue }
                let key = file.ledgerKey
                let base = real[root.path] ?? root.canonical.path
                real[root.path] = base
                try cancel.check()
                let here = found[root.path]?[key] ?? []
                let old = (ledger[key] ?? []).reversed().filter {
                    let path = URL(fileURLWithPath: $0).canonical.path
                    // The second copy does not replace the first one, and the other way round.
                    return path.hasPrefix(base + "/") || !second && profile.skipAnywhere && other.map(path.hasPrefix) != true
                }
                if let path = (here + old).first(where: { engine.existingCopy(file, [file.id: $0]) != nil && samples.match(file, URL(fileURLWithPath: $0)) }) { result[file.id] = path }
            }
        }
        return result
    }
}

private extension Array where Element == URL { func appending(_ url: URL?) -> [URL] { self + (url.map { [$0] } ?? []) } }

/// Remembers which files were compared by samples, so typing a project name does not read the card again.
public final class SampleCache: @unchecked Sendable {
    private struct Key: Hashable { let file, copy: String; let size: Int64; let seconds, nanoseconds: Int }
    private let lock = NSLock()
    private var known: [Key: Bool] = [:]
    public init() {}

    func match(_ file: MediaFile, _ copy: URL) -> Bool {
        guard let s = FileStamp(copy) else { return false }
        let key = Key(file: file.id, copy: copy.path, size: s.size, seconds: s.modifiedSeconds, nanoseconds: s.modifiedNanoseconds)
        if let old = lock.withLock({ known[key] }) { return old }
        // Reading a cloud file would download it. Name, size and time have to do there.
        guard !FileIO.isDataless(copy) else { return true }
        guard let own = FileIO.sample(file.url, size: file.size) else { return false }
        let same = own == FileIO.sample(copy, size: file.size)
        lock.withLock { known[key] = same }
        return same
    }
}
