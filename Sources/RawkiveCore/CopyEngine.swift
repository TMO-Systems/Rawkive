import Foundation

/// Proof that a card file and a copy had the same contents, and what both looked like at that time.
public struct VerifiedPair: Sendable {
    public let source: MediaFile
    public let copy: URL
    let sourceStamp: FileStamp
    let copyStamp: FileStamp
}

public struct WorkProgress: Sendable {
    public init() {}
    public var doneBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var doneFiles = 0
    public var totalFiles = 0
    public var current = ""
    public var fraction: Double { totalBytes > 0 ? min(1, Double(doneBytes) / Double(totalBytes)) : 0 }
}

public struct FileFailure: Sendable, Codable, Hashable {
    public let path: String
    public let reason: String
}

public struct CopyResult: Sendable {
    public init() {}
    public var copied = 0
    public var alreadyThere = 0
    public var copiedBytes: Int64 = 0
    public var failures: [FileFailure] = []
    public var verified: [VerifiedPair] = []
    public var cancelled = false
    public var folders: Set<String> = []
    public var isComplete: Bool { failures.isEmpty && !cancelled }
}

public struct NotEnoughSpace: Error { public let volume: String; public let needed: Int64; public let available: Int64 }

public struct CopyEngine: Sendable {
    public init() {}

    /// Checks free space for everything that is not there yet.
    public func checkSpace(_ plan: [PlannedGroup], known: [String: String] = [:]) throws {
        var needed: [String: (URL, Int64)] = [:]
        for item in plan.flatMap(\.files) where existingCopy(item.file, known) == nil {
            let target = item.url(suffix: 0)
            if FileStamp(target)?.size == item.file.size { continue }
            let folder = nearestExisting(item.folder)
            let values = try folder.resourceValues(forKeys: [.volumeURLKey])
            let volume = values.volume?.path ?? "/"
            needed[volume, default: (folder, 0)].1 += item.file.size
        }
        for (volume, (folder, bytes)) in needed {
            let v = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
            let free = max(v.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v.volumeAvailableCapacity ?? 0))
            if free < bytes { throw NotEnoughSpace(volume: volume, needed: bytes, available: free) }
        }
    }

    /// Copies, reads every copy back and compares it. Existing files are never replaced.
    /// - Parameter known: earlier copies by `MediaFile.ledgerKey`. They are skipped if still present.
    /// - Parameter verifyKnown: also compares skipped files, which is required before deleting them.
    public func run(_ plan: [PlannedGroup], known: [String: String] = [:], verifyKnown: Bool = false,
                    cancel: CancelToken, progress: @escaping (WorkProgress) -> Void) -> CopyResult {
        var result = CopyResult()
        var state = WorkProgress()
        let all = plan.flatMap(\.files)
        state.totalFiles = all.count
        state.totalBytes = all.reduce(0) { $0 + $1.file.size * 2 }
        var claimed = Set<String>()

        for planned in plan {
            if cancel.isCancelled { result.cancelled = true; break }
            var open = planned.files
            // Skip what an earlier run has already copied.
            open.removeAll { item in
                guard let old = existingCopy(item.file, known) else { return false }
                if verifyKnown {
                    guard let pair = try? compare(item.file, old, cancel) else { return false }
                    result.verified.append(pair)
                }
                result.alreadyThere += 1
                state.doneFiles += 1
                state.doneBytes += item.file.size * 2
                progress(state)
                return true
            }
            if open.isEmpty { continue }

            // One suffix for the whole group keeps its names matching.
            var suffix = 1
            var present: [String: VerifiedPair] = [:]
            search: while true {
                present = [:]
                for item in open {
                    if cancel.isCancelled { break search }
                    let target = item.url(suffix: suffix)
                    var s = stat()
                    let exists = lstat(target.path, &s) == 0
                    if claimed.contains(target.path.lowercased()) { suffix += 1; continue search }
                    if exists {
                        guard let pair = try? compare(item.file, target, cancel) else { suffix += 1; continue search }
                        present[item.file.id] = pair
                    }
                }
                break
            }
            if cancel.isCancelled { result.cancelled = true; break }

            for item in open {
                let target = item.url(suffix: suffix)
                claimed.insert(target.path.lowercased())
                state.current = item.file.name
                let before = state.doneBytes
                progress(state)
                if let pair = present[item.file.id] {
                    result.alreadyThere += 1
                    result.verified.append(pair)
                    result.folders.insert(item.folder.path)
                } else {
                    do {
                        let pair = try copyOne(item.file, to: target, cancel: cancel) { n in
                            state.doneBytes += n
                            progress(state)
                        }
                        result.copied += 1
                        result.copiedBytes += item.file.size
                        result.verified.append(pair)
                        result.folders.insert(item.folder.path)
                    } catch is CancellationError {
                        result.cancelled = true
                        return result
                    } catch {
                        result.failures.append(FileFailure(path: item.file.relativePath, reason: describe(error)))
                    }
                }
                state.doneBytes = before + item.file.size * 2
                state.doneFiles += 1
                progress(state)
            }
        }
        return result
    }

    func copyOne(_ file: MediaFile, to target: URL, cancel: CancelToken, progress: (Int64) -> Void) throws -> VerifiedPair {
        let folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".rawkive-\(UUID().uuidString).partial")
        defer { unlink(partial.path) }
        guard let before = FileStamp(file.url) else { throw FileIOError.posix(ENOENT, file.url.path) }
        let read = try FileIO.copy(file.url, to: partial, cancel: cancel, progress: progress)
        guard FileStamp(file.url) == before else { throw FileIOError.changedWhileReading }
        let written = try FileIO.hash(partial, cancel: cancel, progress: progress)
        guard read == written else { throw FileIOError.mismatch }
        var dates: [FileAttributeKey: Any] = [.modificationDate: file.modified]
        if let created = try? file.url.resourceValues(forKeys: [.creationDateKey]).creationDate { dates[.creationDate] = created }
        try? FileManager.default.setAttributes(dates, ofItemAtPath: partial.path)
        try FileIO.publish(partial, as: target)
        guard let after = FileStamp(target), after.size == before.size else { throw FileIOError.mismatch }
        return VerifiedPair(source: file, copy: target, sourceStamp: before, copyStamp: after)
    }

    /// Full comparison. Nil if the contents differ.
    func compare(_ file: MediaFile, _ copy: URL, _ cancel: CancelToken) throws -> VerifiedPair? {
        guard let a = FileStamp(file.url), let b = FileStamp(copy), a.size == b.size, !FileIO.isDataless(copy) else { return nil }
        guard try FileIO.hash(file.url, cancel: cancel) == FileIO.hash(copy, cancel: cancel) else { return nil }
        guard FileStamp(file.url) == a, FileStamp(copy) == b else { return nil }
        return VerifiedPair(source: file, copy: copy, sourceStamp: a, copyStamp: b)
    }

    func existingCopy(_ file: MediaFile, _ known: [String: String]) -> URL? {
        guard let path = known[file.ledgerKey] else { return nil }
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
    default: return error.localizedDescription
    }
}
