import CryptoKit
import Foundation

/// Finds out which files of a card are already in the folders of a template.
public enum KnownCopies {
    /// Files below a folder with the same size and time as a file on the card, by `MediaFile.ledgerKey`. The name may have changed.
    /// Several can match, for example from two cameras of the same model. The most likely one comes first.
    /// - Parameter book: recognizes renamed files whose contents are only in the cloud.
    public static func search(_ root: URL, for files: [MediaFile], card: URL, book: FingerprintBook = FingerprintBook(), cancel: CancelToken) throws -> [String: [String]] {
        struct Hit { let path, name: String; let time: Int; let cloud: Bool; let size: Int64; let inode: UInt64 }
        let bySize = Dictionary(grouping: files, by: \.size), card = card.canonical.path
        var hits: [Int64: [Hit]] = [:]
        // The size comes with the list of files, so nothing else has to be asked for most of them.
        let walker = FileManager.default.enumerator(at: root.canonical, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) { _, _ in true }
        while let url = walker?.nextObject() as? URL {
            try cancel.check()
            if url.path == card { walker?.skipDescendants(); continue }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bySize[Int64(size)] != nil, let s = FileStamp(url) else { continue }
            hits[s.size, default: []].append(Hit(path: url.path, name: url.lastPathComponent.lowercased(), time: s.modifiedSeconds, cloud: FileIO.isDataless(url), size: s.size, inode: s.inode))
        }
        var found: [String: [String]] = [:]
        for (size, group) in bySize {
            guard let there = hits[size] else { continue }
            let times = Dictionary(grouping: there) { $0.time % 900 }, clouds = there.reduce(0) { $0 + ($1.cloud ? 1 : 0) }
            for key in Set(group.map(\.ledgerKey)) {
                let file = group.first { $0.ledgerKey == key }!, name = file.name.lowercased(), time = Int(file.modified.timeIntervalSince1970)
                let near = Set([-1, 0, 1].map { (time + $0) % 900 }).flatMap { times[$0] ?? [] }
                let good = near.filter { h in
                    guard sameTime(time, h.time, exact: h.cloud) else { return false }
                    if h.name == name { return true }
                    // Nothing can be compared here. A wrong guess would cost a recording, and copying twice costs only space.
                    return h.cloud ? book.keys(inode: h.inode).contains(key) || group.count == 1 && clouds == 1 && size > 0 : size > 0
                }
                if !good.isEmpty { found[key] = good.sorted { ($0.name == name ? 0 : 1, abs($0.time - time), $0.path) < ($1.name == name ? 0 : 1, abs($1.time - time), $1.path) }.map(\.path) }
            }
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
        let stray = profile.strayGuide(contents)
        let main = MediaCategory.allCases.filter { c in contents.files.contains { $0.category == c } }.compactMap { profile.root(for: $0 == .sidecar ? stray : $0, device: contents.device, cardID: cardID) }
        return (main + profile.backups.filter { !$0.path.isEmpty }.map(\.url)).filter { seen.insert($0.path).inserted }
    }

    /// Files with a copy that is only in the cloud.
    /// - Parameter places: copies in every place by `MediaFile.id`.
    public static func inCloud(_ files: some Sequence<String>, _ places: [[String: String]]) -> Int {
        files.reduce(0) { n, id in n + (places.contains { $0[id].map { FileIO.isDataless(URL(fileURLWithPath: $0)) } == true } ? 1 : 0) }
    }
    public static func isCloud(_ folder: URL) -> Bool { FileIO.isCloud(folder) }

    /// Existing copies that this template skips, by `MediaFile.id`.
    /// Size and time have to match, and samples of the contents. For cloud files see `search`.
    /// - Parameter backup: looks there instead of in the main place.
    /// - Parameter ledger: every earlier copy, also under another name.
    /// - Parameter found: results of `search` by the path of the main folder.
    public static func skipped(_ contents: CardContents, _ profile: Profile, cardID: String, in backup: BackupPlace? = nil, ledger: [String: [String]], found: [String: [String: [String]]], samples: SampleCache = SampleCache(), cancel: CancelToken = CancelToken()) throws -> [String: String] {
        guard profile.skipKnown else { return [:] }
        var result: [String: String] = [:]
        let engine = CopyEngine(), stray = profile.strayGuide(contents)
        var real: [String: String] = [:]
        let others = profile.backups.filter { !$0.path.isEmpty }.map { $0.url.canonical.path + "/" }
        for group in contents.groups {
            guard let lead = group.lead else { continue }
            for file in group.files where profile.includes(file) {
                let guide = file.category == .sidecar ? lead : file, kind = guide.category == .sidecar ? stray : guide.category
                guard let root = backup?.url ?? profile.root(for: kind, device: contents.device, cardID: cardID) else { continue }
                let key = file.ledgerKey
                let base = real[root.path] ?? root.canonical.path
                real[root.path] = base
                try cancel.check()
                let here = found[root.path]?[key] ?? []
                let old = (ledger[key] ?? []).reversed().filter {
                    let path = URL(fileURLWithPath: $0).canonical.path
                    // A backup does not replace the main copy, and the other way round.
                    return path.hasPrefix(base + "/") || backup == nil && profile.skipAnywhere && !others.contains(where: path.hasPrefix)
                }
                if let path = (here + old).first(where: { engine.existingCopy(file, [file.id: $0]) != nil && samples.match(file, URL(fileURLWithPath: $0)) }) { result[file.id] = path }
            }
        }
        return result
    }
}

/// Remembers which files were compared by samples, so typing a project name does not read the card again.
public final class SampleCache: @unchecked Sendable {
    private struct Key: Hashable { let path: String; let size: Int64; let seconds, nanoseconds: Int }
    private let lock = NSLock()
    private var known: [Key: Data] = [:]
    public init() {}

    func match(_ file: MediaFile, _ copy: URL) -> Bool {
        guard let there = FileStamp(copy) else { return false }
        // Reading a cloud file would download it. Size and time have to do there.
        guard !FileIO.isDataless(copy) else { return true }
        guard there.size == file.size, let here = FileStamp(file.url), let own = sample(file.url, here) else { return false }
        return own == sample(copy, there)
    }

    private func sample(_ url: URL, _ s: FileStamp) -> Data? {
        let key = Key(path: url.path, size: s.size, seconds: s.modifiedSeconds, nanoseconds: s.modifiedNanoseconds)
        if let old = lock.withLock({ known[key] }) { return old }
        guard let new = FileIO.sample(url, size: s.size).map({ Data(SHA256.hash(data: $0)) }) else { return nil }
        lock.withLock { known[key] = new }
        return new
    }
}
