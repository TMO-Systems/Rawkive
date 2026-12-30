import Foundation

public enum CompareStatus: Sendable { 
    case present, partial, missing
    /// Copied and checked in an earlier import, but no copy could be compared now.
    case remembered
}

public struct ComparedGroup: Identifiable, Sendable {
    public var id: String { group.id }
    public let group: MediaGroup
    public let status: CompareStatus
    public let found: [VerifiedPair]
    /// All files of a group that is complete only with copies in the cloud, which nobody has read.
    public var withCloud: [VerifiedPair] = []
}

public struct CompareResult: Sendable {
    public var groups: [ComparedGroup] = []
    /// Cloud files that were skipped because they are not on this Mac.
    public var skippedCloudFiles = 0
    /// Files of the card whose copy seems to be one of those. Their originals stay.
    public var cloudOnly = 0
    public var unreadable: [String] = []

    /// Files that may go: every recording of their group has a verified copy.
    public var removable: [VerifiedPair] { groups.filter { $0.status == .present && !$0.group.isProtected }.flatMap(\.found) }
    /// Files that stay because they were protected in the camera.
    public var protected: Int { groups.filter { $0.status != .missing && $0.group.isProtected }.reduce(0) { $0 + $1.group.files.count } }
    /// - Parameter cloud: also files whose copy is only in the cloud, if the user accepts that.
    /// - Parameter protected: also recordings that were protected in the camera, if the user wants that.
    public func removable(cloud: Bool, protected: Bool = false) -> [VerifiedPair] {
        groups.filter { protected || !$0.group.isProtected }.flatMap { cloud && !$0.withCloud.isEmpty ? $0.withCloud : $0.status == .present ? $0.found : [] }
    }
}

public struct CleanResult: Sendable {
    public var deleted = 0
    public var deletedBytes: Int64 = 0
    public var kept: [FileFailure] = []
}

public enum CardCleaner {
    /// Finds every card file in the target folders by its full contents. Names do not matter.
    /// - Parameter backups: files then need a copy in each of these as well.
    /// - Parameter book: tells which files were copied before, without reading their copies.
    /// - Parameter ledger: every earlier copy. Tells what Rawkive called files that are only in the cloud now.
    public static func compare(_ contents: CardContents, with targets: [URL], backups: [URL] = [], book: FingerprintBook = FingerprintBook(), ledger: [String: [String]] = [:], cancel: CancelToken,
                               progress: @escaping (WorkProgress) -> Void) throws -> CompareResult {
        var result = CompareResult()
        let sizes = Set(contents.files.map(\.size))
        let card = contents.root.canonical.path
        var candidates: [Int64: [URL]] = [:]
        var seen = Set<String>()
        var clouds: [Int64: [(url: URL, stamp: FileStamp)]] = [:]
        let trust = CloudTrust(contents.files, book: book, ledger: ledger)
        let others = backups.map { $0.canonical.path + "/" }
        /// 0 for the compared folders, then come the backups.
        func place(_ url: URL) -> Int { others.firstIndex { url.path.hasPrefix($0) }.map { $0 + 1 } ?? 0 }
        for target in targets + backups {
            let root = target.canonical
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) { url, _ in
                result.unreadable.append(url.path)
                return true
            }
            while let url = walker?.nextObject() as? URL {
                try cancel.check()
                let path = url.path
                // The card is never proof of its own contents.
                if path == card || path.hasPrefix(card + "/") { walker?.skipDescendants(); continue }
                guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true,
                      let size = v.fileSize, size > 0, sizes.contains(Int64(size)), seen.insert(path).inserted else { continue }
                if FileIO.isDataless(url) { result.skippedCloudFiles += 1; if let s = FileStamp(url) { clouds[s.size, default: []].append((url, s)) }; continue }
                candidates[Int64(size), default: []].append(url)
            }
        }

        var state = WorkProgress()
        state.totalFiles = contents.files.count
        state.totalBytes = contents.totalBytes
        // Nil for files that could not be read.
        var hashes: [String: (Data, FileStamp)?] = [:]
        /// Reads all of them at the same time. `tick` belongs to the first one.
        func read(_ urls: [URL], _ tick: (Int64) -> Void) throws {
            let lock = NSLock()
            FileIO.each(urls.count) { i in
                guard let before = FileStamp(urls[i]), let hash = try? FileIO.hash(urls[i], cancel: cancel, progress: { if i == 0 { tick($0) } }),
                      FileStamp(urls[i]) == before else { return lock.withLock { hashes[urls[i].path] = .some(nil) } }
                lock.withLock { hashes[urls[i].path] = (hash, before) }
            }
            try cancel.check()
        }
        func fingerprint(_ url: URL) throws -> (Data, FileStamp)? {
            if hashes[url.path] == nil { try read([url]) { _ in } }
            return hashes[url.path] ?? nil
        }

        for group in contents.groups {
            var found: [VerifiedPair] = [], unread: [VerifiedPair] = []
            for file in group.files {
                try cancel.check()
                state.current = file.name
                let before = state.doneBytes
                if candidates[file.size] != nil || clouds[file.size] != nil || book.has(size: file.size) {
                    let options = candidates[file.size] ?? []
                    // The card and the first candidate on every drive work at the same time. Each of them is needed anyway.
                    var drives = Set<Int32>(), places = Set<Int>()
                    let first = options.filter { url in
                        guard places.insert(place(url)).inserted, hashes[url.path] == nil, let s = FileStamp(url) else { return false }
                        return drives.insert(s.device).inserted
                    }
                    try read([file.url] + first) { state.doneBytes += $0; progress(state) }
                }
                if candidates[file.size] != nil || clouds[file.size] != nil, let own = try fingerprint(file.url) {
                    var copies: [Int: VerifiedPair.Copy] = [:]
                    for url in candidates[file.size] ?? [] {
                        let place = place(url)
                        if copies[place] != nil { continue }
                        guard let other = try fingerprint(url), other.0 == own.0,
                              (other.1.device, other.1.inode) != (own.1.device, own.1.inode),
                              // Two names of one file are one copy.
                              !copies.values.contains(where: { ($0.stamp.device, $0.stamp.inode) == (other.1.device, other.1.inode) }) else { continue }
                        copies[place] = .init(url: url, stamp: other.1)
                        if copies.count > backups.count { break }
                    }
                    if copies.count > backups.count, let first = copies[0] {
                        found.append(VerifiedPair(source: file, copy: first.url, sourceStamp: own.1, copyStamp: first.stamp, backups: backups.indices.compactMap { copies[$0 + 1] }, hash: own.0))
                    } else {
                        for c in clouds[file.size] ?? [] where copies[place(c.url)] == nil && trust.accepts(c.url, c.stamp, for: file, hash: own.0) { copies[place(c.url)] = .init(url: c.url, stamp: c.stamp, cloud: true) }
                        if copies.count > backups.count, let first = copies[0] {
                            unread.append(VerifiedPair(source: file, copy: first.url, sourceStamp: own.1, copyStamp: first.stamp, backups: backups.indices.compactMap { copies[$0 + 1] }, hash: own.0, copyInCloud: first.cloud))
                        }
                    }
                }
                state.doneBytes = before + file.size
                state.doneFiles += 1
                progress(state)
            }
            let ids = Set(found.map(\.source.id)), unreadIDs = Set(unread.map(\.source.id))
            let needed = group.primaries.isEmpty ? group.files : group.primaries
            func remembered(_ f: MediaFile) -> Bool { (hashes[f.url.path] ?? nil).map { book.has($0.0) } == true }
            let status: CompareStatus = needed.allSatisfy { ids.contains($0.id) } ? .present
                : needed.allSatisfy { ids.contains($0.id) || remembered($0) } ? .remembered : (found.isEmpty ? .missing : .partial)
            result.cloudOnly += group.files.filter { f in !ids.contains(f.id) && clouds[f.size]?.contains { KnownCopies.sameTime($0.stamp.modifiedSeconds, Int(f.modified.timeIntervalSince1970), exact: true) } == true }.count
            result.groups.append(ComparedGroup(group: group, status: status, found: found, withCloud: !unread.isEmpty && needed.allSatisfy { ids.contains($0.id) || unreadIDs.contains($0.id) } ? found + unread : []))
        }
        return result
    }

    /// After copying: only complete groups may go, so half a recording never stays behind.
    public static func removable(after copy: CopyResult, plan: [PlannedGroup], protected: Bool = false) -> [VerifiedPair] {
        let pairs = Dictionary((copy.verified + copy.accepted).map { ($0.source.id, $0) }, uniquingKeysWith: { a, _ in a })
        return plan.flatMap { planned -> [VerifiedPair] in
            // The user protected it in the camera, so nothing of it goes unless that is wanted. The camera needs its own files.
            if planned.group.isProtected && !protected || planned.files.contains(where: \.file.isExtra) { return [] }
            let found = planned.files.compactMap { pairs[$0.file.id] }
            let ids = Set(found.map(\.source.id))
            let complete = found.count == planned.files.count && planned.group.primaries.allSatisfy { ids.contains($0.id) }
            return complete ? found : []
        }
    }

    /// Deletes card files for good. Each one is kept if it or its copy changed since the comparison.
    /// - Parameter protected: also files that were protected in the camera. Without it they stay, even if they are in the list.
    /// - Parameter requireOtherVolume: only tests turn this off.
    public static func delete(_ pairs: [VerifiedPair], cardRoot: URL, protected: Bool = false, requireOtherVolume: Bool = true, cancel: CancelToken = CancelToken()) -> CleanResult {
        var result = CleanResult()
        let root = cardRoot.canonical.path + "/"
        // Copies made by another program may not have their names on the drive yet.
        do { try FileIO.settle(Set(pairs.flatMap { $0.copies.map(\.url) }.map { $0.deletingLastPathComponent().path })) } catch {
            result.kept = pairs.map { FileFailure(path: $0.source.relativePath, reason: describe(error)) }
            return result
        }
        for pair in pairs {
            if cancel.isCancelled { break }
            func keep(_ reason: String) { result.kept.append(FileFailure(path: pair.source.relativePath, reason: reason)) }
            guard pair.source.url.path.hasPrefix(root) else { keep("not on the card"); continue }
            guard let source = FileStamp(pair.source.url), source == pair.sourceStamp else { keep("changed on the card"); continue }
            guard let copy = FileStamp(pair.copy), copy == pair.copyStamp else { keep("copy changed or missing"); continue }
            guard (source.device, source.inode) != (copy.device, copy.inode) else { keep("same file"); continue }
            if requireOtherVolume, source.device == copy.device { keep("copy is on the same volume"); continue }
            var problem: String?
            for backup in pair.backups where problem == nil {
                guard let now = FileStamp(backup.url), now == backup.stamp else { problem = "copy changed or missing"; continue }
                if (source.device, source.inode) == (now.device, now.inode) || requireOtherVolume && source.device == now.device { problem = "copy is on the same volume" }
            }
            if let problem { keep(FileFailure.backup + problem); continue }
            // Something touched a copy without changing its time, or it was downloaded meanwhile. Only its contents can tell now.
            let doubtful = pair.copies.filter { $0.cloud ? !FileIO.isDataless($0.url) : FileStamp($0.url)?.changed != $0.stamp.changed }.map(\.url)
            if !doubtful.isEmpty {
                guard let again = try? CopyEngine().compare(pair.source, doubtful, cancel), !again.copies.contains(where: { $0 == nil }) else { keep("copy changed or missing"); continue }
            }
            // The mark is asked for now, because it decides about deleting.
            var now = stat()
            guard lstat(pair.source.url.path, &now) == 0 else { keep(String(cString: strerror(errno))); continue }
            let locked = now.st_flags & UInt32(UF_IMMUTABLE) != 0
            if locked, !protected { keep("protected in the camera"); continue }
            if locked, chflags(pair.source.url.path, now.st_flags & ~UInt32(UF_IMMUTABLE)) != 0 { keep(String(cString: strerror(errno))); continue }
            guard unlink(pair.source.url.path) == 0 else {
                let reason = String(cString: strerror(errno))
                if locked { chflags(pair.source.url.path, now.st_flags) }
                keep(reason); continue
            }
            result.deleted += 1
            result.deletedBytes += source.size
        }
        return result
    }
}
