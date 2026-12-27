import Foundation

/// The checksum of a recording from the time its copy was checked.
/// It shows later that exactly this file was copied before, even if the copy is only in the cloud or has another name.
public struct Fingerprint: Codable, Hashable, Sendable {
    public struct Copy: Codable, Hashable, Sendable {
        public let path: String
        /// Stays the same if the file gets another name on the same drive.
        public let inode: UInt64
    }
    /// SHA-256 as text.
    public let hash: String
    /// See `MediaFile.ledgerKey`.
    public let key: String
    public let size: Int64
    public let copies: [Copy]

    init(_ hash: Data, of file: MediaFile, copies: [(URL, FileStamp)]) {
        self.hash = Self.text(hash); key = file.ledgerKey; size = file.size
        self.copies = copies.map { Copy(path: $0.0.path, inode: $0.1.inode) }
    }
    static func text(_ hash: Data) -> String { hash.map { String(format: "%02x", $0) }.joined() }
}

/// All fingerprints, ready for looking up.
public struct FingerprintBook: Sendable {
    private var hashes = Set<String>(), sizes = Set<Int64>()
    /// The checksums of a file number, by the name the file had on the card.
    private var inodes: [UInt64: [String: Set<String>]] = [:]
    public init(_ list: [Fingerprint] = []) { add(list) }

    public mutating func add(_ list: [Fingerprint]) {
        for f in list {
            hashes.insert(f.hash); sizes.insert(f.size)
            for c in f.copies { inodes[c.inode, default: [:]][f.key, default: []].insert(f.hash) }
        }
    }
    /// Leaves out what the book already knows about the same copies.
    public func unknown(_ list: [Fingerprint]) -> [Fingerprint] {
        list.filter { f in !hashes.contains(f.hash) || !f.copies.allSatisfy { inodes[$0.inode]?[f.key]?.contains(f.hash) == true } }
    }
    func has(size: Int64) -> Bool { sizes.contains(size) }
    func has(_ hash: Data) -> Bool { hashes.contains(Fingerprint.text(hash)) }
    /// What the file with this number was called on the card.
    func keys(inode: UInt64) -> Set<String> { Set((inodes[inode] ?? [:]).keys) }
    /// Checksums of the file with this number. Empty if it was never checked under this name.
    func hashes(inode: UInt64, key: String) -> Set<String> { inodes[inode]?[key] ?? [] }
}

/// Decides whether a copy that is only in the cloud may stand in for a checked one, if the user wants that.
/// Its contents are never read, because that would download them.
public struct CloudTrust: Sendable {
    private let book: FingerprintBook, ledger: [String: [String]]
    /// Files of the card that look the same from outside. A name does not tell which one the copy belongs to.
    private let twins: Set<String>

    public init(_ files: [MediaFile], book: FingerprintBook, ledger: [String: [String]]) {
        self.book = book; self.ledger = ledger
        twins = Set(Dictionary(grouping: files, by: \.ledgerKey).filter { $0.value.count > 1 }.keys)
    }

    /// - Parameter hash: the contents of the card file, read just now.
    func accepts(_ copy: URL, _ stamp: FileStamp, for file: MediaFile, hash: Data) -> Bool {
        guard stamp.size == file.size, KnownCopies.sameTime(stamp.modifiedSeconds, Int(file.modified.timeIntervalSince1970), exact: true) else { return false }
        // The checksum from the import decides, also against a matching name.
        let known = book.hashes(inode: stamp.inode, key: file.ledgerKey)
        if !known.isEmpty { return known.contains(Fingerprint.text(hash)) }
        if twins.contains(file.ledgerKey) { return false }
        if copy.lastPathComponent.lowercased() == file.name.lowercased() { return true }
        // Rawkive gave it this name in an import before there were checksums.
        let path = copy.canonical.path
        return ledger[file.ledgerKey]?.contains { URL(fileURLWithPath: $0).canonical.path == path } == true
    }
}

/// One line per file. New ones are added at the end, so a long history does not slow down an import.
public struct FingerprintFile: Sendable {
    let url: URL
    public init(folder: URL) { url = folder.appendingPathComponent("fingerprints.jsonl") }

    public func load() -> [Fingerprint] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        // A line that a crash cut off is left out.
        return data.split(separator: 10).compactMap { try? decoder.decode(Fingerprint.self, from: Data($0)) }
    }

    public func add(_ list: [Fingerprint]) throws {
        if list.isEmpty { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data([10])
        for f in list { data += try encoder.encode(f); data.append(10) }
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard fd >= 0 else { throw FileIO.fail(url.path) }
        try FileHandle(fileDescriptor: fd, closeOnDealloc: true).write(contentsOf: data)
    }
}
