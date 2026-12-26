import Foundation

/// Proof that a card file and its copy had the same contents, and what both looked like at that time.
/// If a second copy is wanted, this only exists once both are proven.
public struct VerifiedPair: Sendable {
    struct Copy: Sendable { let url: URL; let stamp: FileStamp }
    public let source: MediaFile
    public let copy: URL
    let sourceStamp: FileStamp
    let copyStamp: FileStamp
    var second: Copy?
    public var hasSecond: Bool { second != nil }
    public var secondCopy: URL? { second?.url }
}

public struct WorkProgress: Sendable {
    public init() {}
    public var doneBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var doneFiles = 0
    public var totalFiles = 0
    public var current = ""
    /// How often every byte is handled: reading and, with a comparison, reading back.
    public var passes: Int64 = 1
    /// Bytes per second need the size of the files and not the size of the work.
    public var freshBytes: Int64 { folders.values.reduce(0) { $0 + $1.doneBytes } / max(1, passes) }
    /// Where this run puts files. Files copied earlier are not included.
    public var folders: [String: FolderProgress] = [:]
    public var fraction: Double { totalBytes > 0 ? min(1, Double(doneBytes) / Double(totalBytes)) : 0 }
}

public struct FolderProgress: Sendable, Equatable {
    public var files = 0, doneFiles = 0
    public var bytes: Int64 = 0, doneBytes: Int64 = 0
    public init(files: Int = 0, doneFiles: Int = 0, bytes: Int64 = 0, doneBytes: Int64 = 0) {
        self.files = files; self.doneFiles = doneFiles; self.bytes = bytes; self.doneBytes = doneBytes
    }
}

public struct FileFailure: Sendable, Codable, Hashable {
    public let path: String
    public let reason: String
    /// Starts the reason if the first copy is fine.
    public static let second = "second copy: "
    public init(path: String, reason: String) { self.path = path; self.reason = reason }
}

public struct CopyResult: Sendable {
    public init() {}
    public var copied = 0
    public var alreadyThere = 0
    public var copiedBytes: Int64 = 0
    public var failures: [FileFailure] = []
    public var verified: [VerifiedPair] = []
    /// Every copy that now exists, by `MediaFile.ledgerKey`. Also without a comparison.
    public var copies: [String: [String]] = [:]
    public var cancelled = false
    public var folders: Set<String> = []
    /// Parts of the card that could not be read. Something may be missing.
    public var unreadable: [String] = []
    public var isComplete: Bool { failures.isEmpty && !cancelled && unreadable.isEmpty }
    /// Files that only lack their second copy.
    public var secondFailures: Int { failures.filter { $0.reason.hasPrefix(FileFailure.second) }.count }
}

public struct NotEnoughSpace: Error { public let volume: String; public let needed: Int64; public let available: Int64 }
/// FAT32 takes no files of 4 GB or more. Better to say so before copying for an hour.
public struct FileTooLarge: Error { public let drive: String; public let limit: Int64 }

/// Room on a drive that files go to.
public struct DriveSpace: Sendable, Equatable, Identifiable {
    public var id: String { volume }
    public let volume: String, name: String
    public let needed: Int64, available: Int64
    /// The largest new file, and the largest that this drive can store.
    public var largest: Int64 = 0, limit: Int64?
    public var isEnough: Bool { available >= needed }
}

/// Names that running imports are about to use. Two cards can go into one project at the same time.
final class Claims: @unchecked Sendable {
    static let shared = Claims()
    private let lock = NSLock()
    private var taken = Set<String>()
    func contains(_ path: String) -> Bool { lock.withLock { taken.contains(path) } }
    /// All or nothing.
    func take(_ paths: [String]) -> Bool { lock.withLock { if !taken.isDisjoint(with: paths) { return false }; taken.formUnion(paths); return true } }
    func release(_ paths: Set<String>) { lock.withLock { taken.subtract(paths) } }
}

public struct CopyEngine: Sendable {
    public init() {}

    /// Checks free space for everything that is not there yet.
    public func checkSpace(_ plan: [PlannedGroup], known: [String: String] = [:], knownSecond: [String: String] = [:]) throws {
        let all = try space(plan, known: known, knownSecond: knownSecond)
        for s in all { if let limit = s.limit, s.largest > limit { throw FileTooLarge(drive: s.name, limit: limit) } }
        if let s = all.first(where: { !$0.isEnough }) { throw NotEnoughSpace(volume: s.volume, needed: s.needed, available: s.available) }
    }

    /// What is needed and free on every drive of the plan.
    public func space(_ plan: [PlannedGroup], known: [String: String] = [:], knownSecond: [String: String] = [:]) throws -> [DriveSpace] {
        var needed: [String: (URL, Int64)] = [:], largest: [String: Int64] = [:]
        var folders: [String: (String, URL)] = [:]
        for item in plan.flatMap(\.files) {
            for (place, folder) in [item.folder, item.second].enumerated() {
                guard let folder, existingCopy(item.file, place == 0 ? known : knownSecond) == nil else { continue }
                let target = folder.appendingPathComponent(item.url(suffix: 0).lastPathComponent)
                if FileStamp(target)?.size == item.file.size { continue }
                // Asking once per folder is enough, a card can have thousands of files.
                let (volume, near): (String, URL)
                if let old = folders[folder.path] { (volume, near) = old } else {
                    near = nearestExisting(folder)
                    volume = try near.resourceValues(forKeys: [.volumeURLKey]).volume?.path ?? "/"
                    folders[folder.path] = (volume, near)
                }
                needed[volume, default: (near, 0)].1 += item.file.size
                largest[volume] = max(largest[volume] ?? 0, item.file.size)
            }
        }
        return try needed.sorted { $0.key < $1.key }.map { volume, need in
            let v = try need.0.resourceValues(forKeys: [.volumeNameKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeMaximumFileSizeKey])
            let free = max(v.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v.volumeAvailableCapacity ?? 0))
            return DriveSpace(volume: volume, name: v.volumeName ?? volume, needed: need.1, available: free, largest: largest[volume] ?? 0, limit: v.volumeMaximumFileSize.map(Int64.init).flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// Creates the empty folders of a template.
    public func create(_ folders: [URL]) throws {
        for f in folders { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
    }

    /// Copies, reads every copy back and compares it. Existing files are never replaced.
    /// - Parameter verify: without it copies are not read back. They then never count as verified.
    /// - Parameter known: earlier copies by `MediaFile.id`. They are skipped if still present.
    /// - Parameter knownSecond: the same for second copies. A file is skipped only if both are there.
    /// - Parameter verifyKnown: also compares skipped files, which is required before deleting them.
    public func run(_ plan: [PlannedGroup], known: [String: String] = [:], knownSecond: [String: String] = [:], verifyKnown: Bool = false, verify: Bool = true,
                    cancel: CancelToken, progress: @escaping (WorkProgress) -> Void) -> CopyResult {
        var result = work(plan, known: [known, knownSecond], verifyKnown: verifyKnown, verify: verify, cancel: cancel, progress: progress)
        do { try FileIO.settle(result.folders) } catch {
            // The copies may not survive a power failure, so no original may go.
            result.verified = []
            result.failures.append(FileFailure(path: result.folders.sorted().first ?? "", reason: describe(error)))
        }
        return result
    }

    /// One file of the card and what is known about its copies. Place 0 is the first copy, place 1 the second.
    private struct Item {
        let plan: PlannedFile
        var missing: [Int] = []
        /// Follows the first copy if that one already exists under another project or name.
        var second: PlannedFile?
        private var source: FileStamp?
        private var proofs: [Int: VerifiedPair.Copy] = [:]
        private var changed = false

        init(_ plan: PlannedFile) { self.plan = plan }
        static func places(_ plan: PlannedFile) -> [Int] { plan.secondRoot == nil ? [0] : [0, 1] }

        func target(_ place: Int, _ suffix: Int) -> URL {
            if place == 0 { return plan.url(suffix: suffix) }
            if let second { return second.url(suffix: suffix) }
            return (plan.second ?? plan.folder).appendingPathComponent(plan.url(suffix: suffix).lastPathComponent)
        }

        mutating func prove(_ place: Int, _ url: URL, _ stamp: FileStamp, source new: FileStamp) {
            if let source, source != new { changed = true }
            source = new
            proofs[place] = .init(url: url, stamp: stamp)
        }

        /// Nil until every copy is proven.
        var pair: VerifiedPair? {
            guard !changed, let source, let first = proofs[0] else { return nil }
            if plan.secondRoot != nil, proofs[1] == nil { return nil }
            return VerifiedPair(source: plan.file, copy: first.url, sourceStamp: source, copyStamp: first.stamp, second: proofs[1])
        }
    }

    private func work(_ plan: [PlannedGroup], known: [[String: String]], verifyKnown: Bool, verify: Bool, cancel: CancelToken, progress: @escaping (WorkProgress) -> Void) -> CopyResult {
        var result = CopyResult()
        var state = WorkProgress()
        let all = plan.flatMap(\.files)
        state.totalFiles = all.count
        // Every file is read once and, if verified, read back once. Two drives work at the same time.
        let passes: Int64 = verify ? 2 : 1
        state.passes = passes
        state.totalBytes = all.reduce(0) { $0 + $1.file.size * passes }
        for item in all where Item.places(item).contains(where: { existingCopy(item.file, known[$0]) == nil }) {
            state.folders[item.folder.path, default: FolderProgress()].files += 1
            state.folders[item.folder.path]!.bytes += item.file.size * passes
        }
        var claimed = Set<String>()
        defer { Claims.shared.release(claimed) }
        /// The first number that this run has not used yet, by name. Otherwise 5,000 pictures of one name take minutes.
        var free: [String: Int] = [:]
        for folder in Set(all.map(\.folder) + all.compactMap(\.second)) { FileIO.removeLeftovers(in: folder) }

        for planned in plan {
            if cancel.isCancelled { result.cancelled = true; break }
            var open: [Item] = []
            // Skip what an earlier run has already copied.
            for p in planned.files {
                var item = Item(p)
                let there = Item.places(p).compactMap { place in existingCopy(p.file, known[place]).map { (place: place, url: $0) } }
                var good = Set(there.map(\.place))
                if verifyKnown, !there.isEmpty {
                    good = []
                    if let (source, stamps) = try? compare(p.file, there.map(\.url), cancel) {
                        for (copy, stamp) in zip(there, stamps) { if let stamp { good.insert(copy.place); item.prove(copy.place, copy.url, stamp, source: source) } }
                    }
                }
                item.missing = Item.places(p).filter { !good.contains($0) }
                if item.missing == [1], let first = there.first(where: { $0.place == 0 }) { item.second = p.secondLike(first.url) }
                if !item.missing.isEmpty { open.append(item); continue }
                if let pair = item.pair { result.verified.append(pair) }
                result.alreadyThere += 1
                state.doneFiles += 1
                state.doneBytes += p.file.size * passes
                progress(state)
            }
            if open.isEmpty { continue }

            // One suffix for the whole group keeps its names matching, in both places.
            let base = open.flatMap { item in item.missing.map { item.target($0, 1).path.lowercased() } }.joined(separator: "\n")
            var suffix = free[base] ?? 1
            var present: [[Int: (stamp: FileStamp, source: FileStamp)]] = []
            search: while true {
                present = open.map { _ in [:] }
                for (n, item) in open.enumerated() {
                    if cancel.isCancelled { break search }
                    let targets = item.missing.map { (place: $0, url: item.target($0, suffix)) }
                    if targets.contains(where: { Claims.shared.contains($0.url.path.lowercased()) }) { suffix += 1; continue search }
                    let existing = targets.filter { var s = stat(); return lstat($0.url.path, &s) == 0 }
                    if existing.isEmpty { continue }
                    guard let (source, stamps) = try? compare(item.plan.file, existing.map(\.url), cancel), !stamps.contains(where: { $0 == nil }) else { suffix += 1; continue search }
                    for (copy, stamp) in zip(existing, stamps) { present[n][copy.place] = (stamp!, source) }
                }
                let names = open.flatMap { item in item.missing.map { item.target($0, suffix).path.lowercased() } }
                if !Claims.shared.take(names) { suffix += 1; continue }
                claimed.formUnion(names)
                if suffix == free[base] ?? 1 { free[base] = suffix + 1 }
                break
            }
            if cancel.isCancelled { result.cancelled = true; break }

            for (n, var item) in open.enumerated() {
                let file = item.plan.file, folder = item.plan.folder.path
                let targets = item.missing.map { (place: $0, url: item.target($0, suffix)) }
                state.current = file.name
                let before = state.doneBytes
                let folderBefore = state.folders[folder]?.doneBytes ?? 0
                progress(state)
                func made(_ url: URL) {
                    result.copies[file.ledgerKey, default: []].append(url.path)
                    result.folders.insert(url.deletingLastPathComponent().path)
                }
                for t in targets { if let p = present[n][t.place] { item.prove(t.place, t.url, p.stamp, source: p.source); made(t.url) } }
                let new = targets.filter { present[n][$0.place] == nil }
                if new.isEmpty { result.alreadyThere += 1 } else {
                    do {
                        let (source, written) = try copyOne(file, to: new.map(\.url), verify: verify, cancel: cancel) { n in
                            state.doneBytes += n
                            state.folders[folder]?.doneBytes += n
                            progress(state)
                        }
                        var errors: [Int: Error] = [:]
                        for (t, outcome) in zip(new, written) {
                            switch outcome {
                            case .success(let stamp):
                                made(t.url)
                                if verify { item.prove(t.place, t.url, stamp, source: source) }
                            case .failure(let error): errors[t.place] = error
                            }
                        }
                        // Without its first copy a file does not count as copied.
                        if errors[new[0].place] == nil { result.copied += 1; result.copiedBytes += file.size }
                        if let error = errors[0] { result.failures.append(FileFailure(path: file.relativePath, reason: describe(error))) }
                        else if let error = errors[1] { result.failures.append(FileFailure(path: file.relativePath, reason: FileFailure.second + describe(error))) }
                    } catch is CancellationError {
                        result.cancelled = true
                        return result
                    } catch {
                        result.failures.append(FileFailure(path: file.relativePath, reason: (new[0].place == 1 ? FileFailure.second : "") + describe(error)))
                    }
                }
                if let pair = item.pair { result.verified.append(pair) }
                state.doneBytes = before + file.size * passes
                state.folders[folder]?.doneBytes = folderBefore + file.size * passes
                state.folders[folder]?.doneFiles += 1
                state.doneFiles += 1
                progress(state)
            }
        }
        return result
    }

    /// Reads the file once and writes it to every target. A target that fails does not stop the others.
    /// Throws if the card file is the problem or if no target is left.
    func copyOne(_ file: MediaFile, to targets: [URL], verify: Bool = true, cancel: CancelToken, progress: (Int64) -> Void) throws -> (source: FileStamp, copies: [Result<FileStamp, Error>]) {
        var errors = [Error?](repeating: nil, count: targets.count)
        for (i, t) in targets.enumerated() {
            do { try FileManager.default.createDirectory(at: t.deletingLastPathComponent(), withIntermediateDirectories: true) } catch { errors[i] = error }
        }
        var open = targets.indices.filter { errors[$0] == nil }
        if open.isEmpty { throw errors[0]! }
        let partials = targets.map { $0.deletingLastPathComponent().appendingPathComponent(".rawkive-\(UUID().uuidString).partial") }
        defer { for p in partials { unlink(p.path) } }
        guard let before = FileStamp(file.url) else { throw FileIOError.posix(ENOENT, file.url.path) }
        let read = try FileIO.copy(file.url, to: open.map { partials[$0] }, cancel: cancel, progress: progress)
        guard FileStamp(file.url) == before else { throw FileIOError.changedWhileReading }
        for (i, error) in zip(open, read.errors) { errors[i] = error }
        open = open.filter { errors[$0] == nil }
        if verify {
            let share = Int64(open.count)
            for (i, hash) in zip(open, hashes(open.map { partials[$0] }, cancel, { progress($0 / share) })) {
                switch hash {
                case .success(let h): if h != read.hash { errors[i] = FileIOError.mismatch }
                case .failure(let e): errors[i] = e
                }
            }
            if let stopped = errors.first(where: { $0 is CancellationError }) ?? nil { throw stopped }
        }
        var dates: [FileAttributeKey: Any] = [.modificationDate: file.modified]
        if let created = try? file.url.resourceValues(forKeys: [.creationDateKey]).creationDate { dates[.creationDate] = created }
        return (before, targets.indices.map { i in
            if let e = errors[i] { return .failure(e) }
            return Result {
                try? FileManager.default.setAttributes(dates, ofItemAtPath: partials[i].path)
                try FileIO.publish(partials[i], as: targets[i])
                guard let after = FileStamp(targets[i]), after.size == before.size else { throw FileIOError.mismatch }
                return after
            }
        })
    }

    /// Reads files on different drives at the same time.
    private func hashes(_ urls: [URL], _ cancel: CancelToken, _ progress: (Int64) -> Void = { _ in }) -> [Result<Data, Error>] {
        var results = [Result<Data, Error>](repeating: .failure(FileIOError.mismatch), count: urls.count)
        if urls.isEmpty { return results }
        let lock = NSLock()
        FileIO.each(urls.count) { i in
            let r = Result { try FileIO.hash(urls[i], cancel: cancel) { n in lock.withLock { progress(n) } } }
            lock.withLock { results[i] = r }
        }
        return results
    }

    /// Full comparison with several copies, reading the card once. Nil for a copy that differs.
    func compare(_ file: MediaFile, _ copies: [URL], _ cancel: CancelToken) throws -> (source: FileStamp, copies: [FileStamp?]) {
        guard let source = FileStamp(file.url) else { throw FileIOError.posix(ENOENT, file.url.path) }
        let before = copies.map { FileStamp($0) }
        let open = copies.indices.filter { before[$0]?.size == source.size && !FileIO.isDataless(copies[$0]) }
        var good = [FileStamp?](repeating: nil, count: copies.count)
        if open.isEmpty { return (source, good) }
        let all = hashes([file.url] + open.map { copies[$0] }, cancel)
        let own = try all[0].get()
        for (i, hash) in zip(open, all.dropFirst()) where (try? hash.get()) == own && FileStamp(copies[i]) == before[i] { good[i] = before[i] }
        try cancel.check()
        guard FileStamp(file.url) == source else { throw FileIOError.changedWhileReading }
        return (source, good)
    }

    func existingCopy(_ file: MediaFile, _ known: [String: String]) -> URL? {
        guard let path = known[file.id] else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let copy = FileStamp(url), copy.size == file.size, let own = FileStamp(file.url),
              (copy.device, copy.inode) != (own.device, own.inode) else { return nil }
        return url
    }

    func nearestExisting(_ url: URL) -> URL {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.path != "/" { u.deleteLastPathComponent() }
        return u
    }
}

func describe(_ error: Error) -> String {
    switch error {
    case FileIOError.posix(let code, _): return String(cString: strerror(code))
    case FileIOError.changedWhileReading: return "changed while reading"
    case FileIOError.mismatch: return "checksum mismatch"
    default:
        // macOS wraps the real reason, and its own text names files and folders.
        if let code = posixCode(error) { return String(cString: strerror(code)) }
        return error.localizedDescription
    }
}

private func posixCode(_ error: Error) -> Int32? {
    var next: NSError? = error as NSError
    while let e = next {
        if e.domain == NSPOSIXErrorDomain { return Int32(e.code) }
        next = e.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return nil
}
