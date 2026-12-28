import Foundation

/// Proof that a card file and its copy had the same contents, and what both looked like at that time.
/// If backups are wanted, this only exists once every one of them is proven.
public struct VerifiedPair: Sendable {
    struct Copy: Sendable {
        let url: URL; let stamp: FileStamp
        /// Not on this Mac, so its contents were not compared. See `CloudTrust`.
        var cloud = false
    }
    public let source: MediaFile
    public let copy: URL
    let sourceStamp: FileStamp
    let copyStamp: FileStamp
    var backups: [Copy] = []
    let hash: Data
    var copyInCloud = false
    /// At least one copy is only in the cloud and was not read. Such a pair only exists if the user accepts that.
    public var isUnread: Bool { copies.contains(where: \.cloud) }
    public var backupCopies: [URL] { backups.map(\.url) }
    var copies: [Copy] { [Copy(url: copy, stamp: copyStamp, cloud: copyInCloud)] + backups }
    public var fingerprint: Fingerprint { Fingerprint(hash, of: source, copies: copies.map { ($0.url, $0.stamp) }) }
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
    public var freshBytes: Int64 { (earlierBytes + folders.values.reduce(0) { $0 + $1.doneBytes }) / max(1, passes) }
    var earlierBytes: Int64 = 0
    /// The size of the files, however many places they go to.
    public var size: Int64 = 0
    /// One round fills all places, or the main place and every backup get a round of their own.
    public var rounds = 1, round = 0
    /// The place that is filled now, 0 for the main one. Nil while all are filled at once.
    public var place: Int?
    public var roundFraction: Double {
        let one = Double(totalBytes) / Double(max(1, rounds))
        return one > 0 ? min(1, max(0, (Double(doneBytes) - one * Double(round)) / one)) : 0
    }
    /// Everything that is left can also be read from a checked copy.
    public var cardFree = false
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
    /// The backup that lacks the file. Nil if it is about the main place.
    public var place: String?
    /// Starts the reason if only a backup is affected.
    public static let backup = "backup: "
    /// Follows if the file could not be read. Otherwise the drive it goes to is the problem.
    public static let reading = "reading: "
    public var isBackup: Bool { reason.hasPrefix(Self.backup) }
    public init(path: String, reason: String, place: String? = nil) { self.path = path; self.reason = reason; self.place = place }
}

/// Where the engine reads a file.
public enum Origin: Hashable, Sendable {
    case card
    /// 0 is the main place, then come the backups.
    case place(Int)
}

/// Lets the user take the card out while backups are still made from a checked copy.
public final class CardUse: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false, reading = false
    public init() {}
    public func release() { lock.withLock { released = true } }
    public var isFree: Bool { lock.withLock { released && !reading } }
    func begin() -> Bool { lock.withLock { reading = !released; return reading } }
    func end() { lock.withLock { reading = false } }
}

/// How fast each place was read.
private final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var sums: [Origin: (bytes: Double, seconds: Double)] = [:]
    func timer(_ o: Origin) -> ReadTimer {
        { bytes, seconds in self.lock.withLock { let s = self.sums[o] ?? (0, 0); self.sums[o] = (s.bytes + Double(bytes), s.seconds + seconds) } }
    }
    func speed(_ o: Origin) -> Double { lock.withLock { sums[o].map { $0.seconds > 0 ? $0.bytes / $0.seconds : 0 } ?? 0 } }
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
    /// Checked copies with their checksums, also of files that still lack one.
    public var fingerprints: [Fingerprint] = []
    /// Files that were to be checked but are only in the cloud. Their originals stay.
    public var cloudOnly = 0
    /// Files whose copy is only in the cloud and that may go all the same, because the user wants that. They never count as verified.
    public var accepted: [VerifiedPair] = []
    /// Sources that failed on the way. The rest came from another one.
    public var lostOrigins: Set<Origin> = []
    /// Where backups were read from.
    public var backupOrigins: Set<Origin> = []
    public var isComplete: Bool { failures.isEmpty && !cancelled && unreadable.isEmpty }

    /// Adds the files of the camera itself, which only backups get.
    /// - Parameter place: the first of these backups.
    public mutating func add(extras r: CopyResult, place: String) {
        copied += r.copied; copiedBytes += r.copiedBytes; folders.formUnion(r.folders)
        failures += r.failures.map { $0.isBackup ? $0 : FileFailure(path: $0.path, reason: FileFailure.backup + $0.reason, place: place) }
        verified += r.verified; fingerprints += r.fingerprints
        copies.merge(r.copies) { $0 + $1 }
        cancelled = cancelled || r.cancelled
    }
    /// Files that are missing in the main place.
    public var mainFailures: Int { failures.count - failures.filter(\.isBackup).count }
    /// Files that are missing in a backup.
    public func backupFailures(_ place: String? = nil) -> Int { Set(failures.filter { $0.isBackup && (place == nil || $0.place == place) }.map(\.path)).count }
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
    public func checkSpace(_ plan: [PlannedGroup], known: [String: String] = [:], backups: [[String: String]] = []) throws {
        let all = try space(plan, known: known, backups: backups)
        for s in all { if let limit = s.limit, s.largest > limit { throw FileTooLarge(drive: s.name, limit: limit) } }
        if let s = all.first(where: { !$0.isEnough }) { throw NotEnoughSpace(volume: s.volume, needed: s.needed, available: s.available) }
    }

    /// What is needed and free on every drive of the plan.
    public func space(_ plan: [PlannedGroup], known: [String: String] = [:], backups: [[String: String]] = []) throws -> [DriveSpace] {
        var needed: [String: (URL, Int64)] = [:], largest: [String: Int64] = [:]
        var folders: [String: (String, URL)] = [:]
        for item in plan.flatMap(\.files) {
            for place in 0...item.backups.count {
                guard existingCopy(item.file, place == 0 ? known : backups.at(place - 1)) == nil else { continue }
                let target = place == 0 ? item.url(suffix: 0) : item.url(in: item.backups[place - 1], suffix: 0), folder = target.deletingLastPathComponent()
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
    /// - Parameter backups: the same for every backup. A file is skipped only if it is everywhere.
    /// - Parameter verifyKnown: also compares skipped files, which is required before deleting them.
    /// - Parameter trust: with it, copies that are only in the cloud are accepted for deleting.
    public func run(_ plan: [PlannedGroup], known: [String: String] = [:], backups: [[String: String]] = [], order: BackupOrder = .mainFirst, verifyKnown: Bool = false, trust: CloudTrust? = nil, verify: Bool = true,
                    card: CardUse = CardUse(), cancel: CancelToken, progress: @escaping (WorkProgress) -> Void) -> CopyResult {
        Run(engine: self, plan: plan, known: [known] + backups, order: order, verifyKnown: verifyKnown, trust: trust, verify: verify, card: card, cancel: cancel, progress: progress).start()
    }

    /// One file of the card and what is known about its copies. Place 0 is the main one, then come the backups.
    private struct Item {
        let plan: PlannedFile
        /// Copies that exist, from an earlier import or from this one.
        var urls: [Int: URL] = [:]
        /// The contents when the card was first read. Every copy has to match, wherever it is made from.
        var hash: Data?
        var source: FileStamp?
        var proofs: [Int: VerifiedPair.Copy] = [:]
        /// Copies that are only in the cloud and accepted unread. They prove nothing and are never read from.
        var clouds: [Int: VerifiedPair.Copy] = [:]
        /// Places that got a new file.
        var made = Set<Int>()
        /// Neither the card nor a copy could be read. Trying again for every backup would take long.
        var unreadable = false
        var isCloudOnly = false
        var rounds = 0

        var file: MediaFile { plan.file }
        var places: Range<Int> { 0..<plan.backups.count + 1 }

        func target(_ place: Int, _ suffix: Int) -> URL {
            place == 0 ? plan.url(suffix: suffix) : plan.url(in: plan.backups[place - 1], suffix: suffix, like: urls[0])
        }

        /// Nil until every copy is proven.
        var pair: VerifiedPair? {
            guard let source, let hash, let first = proofs[0], places.allSatisfy({ proofs[$0] != nil }) else { return nil }
            return VerifiedPair(source: file, copy: first.url, sourceStamp: source, copyStamp: first.stamp, backups: places.dropFirst().compactMap { proofs[$0] }, hash: hash)
        }
        /// The same with cloud copies in the places that have no proof.
        var accepted: VerifiedPair? {
            let all = proofs.merging(clouds) { a, _ in a }
            guard pair == nil, let source, let hash, let first = all[0], places.allSatisfy({ all[$0] != nil }) else { return nil }
            return VerifiedPair(source: file, copy: first.url, sourceStamp: source, copyStamp: first.stamp, backups: places.dropFirst().compactMap { all[$0] }, hash: hash, copyInCloud: first.cloud)
        }
    }

    /// One import.
    private final class Run {
        let engine: CopyEngine, order: BackupOrder, verifyKnown, verify: Bool, trust: CloudTrust?
        let card: CardUse, cancel: CancelToken, progress: (WorkProgress) -> Void
        let plan: [PlannedGroup]
        /// Reading and, if verified, reading back.
        let passes: Int64
        var items: [[Item]]
        var result = CopyResult(), state = WorkProgress()
        let meter = Meter()
        var claimed = Set<String>()
        /// The first number that this run has not used yet, by name. Otherwise 5,000 pictures of one name take minutes.
        var free: [String: Int] = [:]
        var folders: [Int: Set<String>] = [:]
        var remote: [Int: Bool] = [:], drives: [Int: Int32] = [:]

        init(engine: CopyEngine, plan: [PlannedGroup], known: [[String: String]], order: BackupOrder, verifyKnown: Bool, trust: CloudTrust?, verify: Bool, card: CardUse, cancel: CancelToken, progress: @escaping (WorkProgress) -> Void) {
            self.engine = engine; self.plan = plan; self.order = order; self.verifyKnown = verifyKnown; self.verify = verify; self.trust = trust; passes = verify ? 2 : 1
            self.card = card; self.cancel = cancel; self.progress = progress
            // Asked now, because the card may be gone later.
            items = plan.map { $0.files.map { p in
                var item = Item(plan: p)
                for place in item.places { item.urls[place] = engine.existingCopy(p.file, known.at(place)) }
                return item
            } }
        }

        func start() -> CopyResult {
            defer { Claims.shared.release(claimed) }
            let all = items.flatMap { $0 }, places = Array(all.first?.places ?? 0..<1)
            for folder in Set(all.flatMap { item in item.places.map { item.target($0, 1).deletingLastPathComponent() } }) { FileIO.removeLeftovers(in: folder) }
            let rounds = order == .together ? [places] : places.map { [$0] }
            // In every round a file is read once and, if verified, read back once. Several drives work at the same time.
            state.passes = passes
            state.size = all.reduce(0) { $0 + $1.file.size }
            state.rounds = rounds.count
            state.totalFiles = all.count
            state.totalBytes = state.size * passes * Int64(rounds.count)
            for (n, places) in rounds.enumerated() {
                begin(n, places)
                let goesOn = fill(places)
                settle(places)
                if !goesOn { result.cancelled = true; break }
            }
            for item in items.joined() {
                if item.made.contains(0) || !item.made.isEmpty && item.urls[0] != nil { result.copied += 1; result.copiedBytes += item.file.size }
                else if item.made.isEmpty, item.rounds == rounds.count, item.places.allSatisfy({ item.urls[$0] != nil }) { result.alreadyThere += 1 }
                if let pair = item.pair { result.verified.append(pair) }
                if let pair = item.accepted { result.accepted.append(pair) } else if item.isCloudOnly { result.cloudOnly += 1 }
                if let hash = item.hash, !item.proofs.isEmpty { result.fingerprints.append(Fingerprint(hash, of: item.file, copies: item.proofs.sorted { $0.key < $1.key }.map { ($0.value.url, $0.value.stamp) })) }
            }
            return result
        }

        private func begin(_ round: Int, _ places: [Int]) {
            state.earlierBytes += state.folders.values.reduce(0) { $0 + $1.doneBytes }
            state.folders = [:]; state.doneFiles = 0
            state.round = round; state.place = state.rounds > 1 ? places[0] : nil
            state.doneBytes = state.size * passes * Int64(round)
            for item in items.joined() where places.contains(where: { item.urls[$0] == nil }) {
                state.folders[item.plan.folder.path, default: FolderProgress()].files += 1
                state.folders[item.plan.folder.path]!.bytes += item.file.size * passes
            }
            state.cardFree = round > 0 && items.joined().allSatisfy { item in
                item.unreadable || !copies(item).isEmpty || !item.places.contains { item.urls[$0] == nil || verifyKnown && item.proofs[$0] == nil }
            }
            progress(state)
        }

        /// False if the user stopped it.
        private func fill(_ places: [Int]) -> Bool {
            // One number for the whole group keeps its names matching, in all places. Folders that look like the card keep the names of the card.
            var tracks = places.filter { !looksLikeCard($0) }.isEmpty ? [] : [places.filter { !looksLikeCard($0) }]
            tracks += places.filter(looksLikeCard).map { [$0] }
            for g in items.indices {
                if cancel.isCancelled { return false }
                var open: [Int] = []
                for i in items[g].indices {
                    if verifyKnown { check(g, i, places) }
                    if cancel.isCancelled { return false }
                    if !items[g][i].unreadable, places.contains(where: { items[g][i].urls[$0] == nil }) { open.append(i); continue }
                    items[g][i].rounds += 1
                    state.doneFiles += 1
                    state.doneBytes += items[g][i].file.size * passes
                    progress(state)
                }
                if open.isEmpty { continue }
                var targets: [Int: [(place: Int, url: URL)]] = [:]
                for track in tracks {
                    guard let found = names(g, open, track) else { return false }
                    for (i, list) in found { targets[i, default: []] += list }
                }
                for i in open {
                    guard copy(g, i, targets[i] ?? []) else { return false }
                    items[g][i].rounds += 1
                }
            }
            return true
        }

        private func looksLikeCard(_ place: Int) -> Bool { place > 0 ? plan.first?.files.first?.backups[place - 1].layout == .card : plan.first?.files.first?.isLikeCard == true }

        /// Compares what an earlier import has already copied. What differs is copied again.
        private func check(_ g: Int, _ i: Int, _ places: [Int]) {
            let there = places.compactMap { place in items[g][i].urls[place].map { (place: place, url: $0) } }
            // Reading them would download them. They are there, but they prove nothing.
            let local = there.filter { !FileIO.isDataless($0.url) }
            if local.count < there.count { items[g][i].isCloudOnly = true }
            defer { if let trust { accept(g, i, there.filter { FileIO.isDataless($0.url) }, trust) } }
            if local.isEmpty { return }
            let stamps = (try? same(g, i, local.map(\.url))) ?? local.map { _ in nil }
            for (copy, stamp) in zip(local, stamps) {
                if let stamp { items[g][i].proofs[copy.place] = .init(url: copy.url, stamp: stamp) } else { items[g][i].urls[copy.place] = nil }
            }
        }

        /// Reads the card file, so its checksum can be compared with the one from the import. The copies are not read.
        private func accept(_ g: Int, _ i: Int, _ copies: [(place: Int, url: URL)], _ trust: CloudTrust) {
            let file = items[g][i].file
            if copies.isEmpty { return }
            if items[g][i].hash == nil {
                guard let before = FileStamp(file.url), let hash = try? FileIO.hash(file.url, cancel: cancel), FileStamp(file.url) == before else { return }
                items[g][i].hash = hash; items[g][i].source = before
            }
            guard let hash = items[g][i].hash else { return }
            for c in copies {
                if let stamp = FileStamp(c.url), trust.accepts(c.url, stamp, for: file, hash: hash) { items[g][i].clouds[c.place] = .init(url: c.url, stamp: stamp, cloud: true) }
            }
        }

        private func same(_ g: Int, _ i: Int, _ urls: [URL]) throws -> [FileStamp?] {
            let item = items[g][i]
            if let hash = item.hash { return try engine.compare(hash, size: item.file.size, urls, cancel) }
            let r = try engine.compare(item.file, urls, cancel)
            if let hash = r.hash { items[g][i].hash = hash; items[g][i].source = r.source }
            return r.copies
        }

        /// Finds free names for a group and claims them. Copies that are there under these names already are accepted. Nil if the user stopped it.
        private func names(_ g: Int, _ open: [Int], _ track: [Int]) -> [Int: [(place: Int, url: URL)]]? {
            func targets(_ suffix: Int) -> [(i: Int, place: Int, url: URL)] {
                open.flatMap { i in track.filter { items[g][i].urls[$0] == nil }.map { (i, $0, items[g][i].target($0, suffix)) } }
            }
            let first = targets(1)
            if first.isEmpty { return [:] }
            let base = first.map { $0.url.path.lowercased() }.joined(separator: "\n")
            var suffix = free[base] ?? 1
            search: while true {
                let wanted = targets(suffix)
                var present: [(i: Int, place: Int, url: URL, stamp: FileStamp)] = []
                for i in open {
                    if cancel.isCancelled { return nil }
                    let own = wanted.filter { $0.i == i }
                    if own.contains(where: { Claims.shared.contains($0.url.path.lowercased()) }) { suffix += 1; continue search }
                    let existing = own.filter { var s = stat(); return lstat($0.url.path, &s) == 0 }
                    if existing.isEmpty { continue }
                    guard let stamps = try? same(g, i, existing.map(\.url)), !stamps.contains(where: { $0 == nil }) else { suffix += 1; continue search }
                    for (copy, stamp) in zip(existing, stamps) { present.append((i, copy.place, copy.url, stamp!)) }
                }
                let names = wanted.map { $0.url.path.lowercased() }
                if !Claims.shared.take(names) { suffix += 1; continue }
                claimed.formUnion(names)
                if suffix == free[base] ?? 1 { free[base] = suffix + 1 }
                for p in present { items[g][p.i].proofs[p.place] = .init(url: p.url, stamp: p.stamp); exists(g, p.i, p.place, p.url) }
                return Dictionary(grouping: wanted.filter { items[g][$0.i].urls[$0.place] == nil }, by: \.i).mapValues { $0.map { ($0.place, $0.url) } }
            }
        }

        private func exists(_ g: Int, _ i: Int, _ place: Int, _ url: URL) {
            items[g][i].urls[place] = url
            result.copies[items[g][i].file.ledgerKey, default: []].append(url.path)
            let folder = url.deletingLastPathComponent().path
            result.folders.insert(folder)
            folders[place, default: []].insert(folder)
        }

        /// Copies of this file that can be read instead of the card.
        private func copies(_ item: Item) -> [Int] {
            guard item.hash != nil else { return [] }
            return item.places.filter { p in item.urls[p].map { (item.proofs[p] != nil || !verify && item.made.contains(p)) && !FileIO.isDataless($0) } == true }
        }

        /// The fastest source comes first. Cloud folders and network drives are only used without the card.
        private func origins(_ item: Item, for places: [Int]) -> [Origin] {
            let copies = copies(item), busy = Set(places.map { drive($0, item) })
            func rank(_ o: Origin) -> (Int, Int, Double) {
                let lost = result.lostOrigins.contains(o) ? 1 : 0
                guard case .place(let p) = o else { return (lost, 0, -meter.speed(o)) }
                // Reading and writing on one drive would slow both down.
                return (lost, isRemote(p, item) || busy.contains(drive(p, item)) ? 1 : 0, -meter.speed(o))
            }
            return ([.card] + copies.map(Origin.place)).map { ($0, rank($0)) }.enumerated().sorted { ($0.element.1.0, $0.element.1.1, $0.element.1.2, $0.offset) < ($1.element.1.0, $1.element.1.1, $1.element.1.2, $1.offset) }.map(\.element.0)
        }

        private func base(_ place: Int, _ item: Item) -> URL { place == 0 ? item.plan.root ?? item.plan.folder : item.plan.backups[place - 1].url }
        private func isRemote(_ place: Int, _ item: Item) -> Bool {
            // The main place can be several folders.
            if place == 0, let url = item.urls[0] { return FileIO.isCloud(url) || known(&remote, place) { FileIO.isRemote(base(place, item)) } }
            return known(&remote, place) { FileIO.isRemote(base(place, item)) }
        }
        private func drive(_ place: Int, _ item: Item) -> Int32 {
            known(&drives, place) { var s = stat(); return stat(engine.nearestExisting(base(place, item)).path, &s) == 0 ? s.st_dev : -1 - Int32(place) }
        }
        private func known<T>(_ list: inout [Int: T], _ place: Int, _ find: () -> T) -> T {
            if let old = list[place] { return old }
            let new = find()
            list[place] = new
            return new
        }

        /// True if a source as a whole is the problem, and not just this file.
        private func isLost(_ o: Origin, _ error: Error, _ item: Item) -> Bool {
            let root: URL
            switch o {
            case .card: root = URL(fileURLWithPath: String(item.file.url.path.dropLast(item.file.relativePath.count)))
            case .place(let p): root = base(p, item)
            }
            if !FileManager.default.fileExists(atPath: root.path) { return true }
            guard case FileIOError.posix(let code, _) = error else { return false }
            return ![ENOENT, EACCES, EPERM].contains(code)
        }

        /// False if the user stopped it.
        private func copy(_ g: Int, _ i: Int, _ targets: [(place: Int, url: URL)]) -> Bool {
            let item = items[g][i], file = item.file, folder = item.plan.folder.path
            state.current = file.name
            let before = state.doneBytes, folderBefore = state.folders[folder]?.doneBytes ?? 0
            progress(state)
            if !targets.isEmpty {
                let places = targets.map(\.place), sources = origins(item, for: places)
                var last: Error = FileIOError.posix(ENOENT, file.url.path), done = false
                for origin in sources {
                    var url = file.url
                    if case .place(let p) = origin { url = item.urls[p]! } else if !card.begin() { continue }
                    defer { if origin == .card { card.end() } }
                    do {
                        let r = try engine.copyOne(file, from: url, expecting: items[g][i].hash, to: targets.map(\.url), verify: verify, cancel: cancel,
                                                   timer: meter.timer(origin), copyTimer: { [meter] in meter.timer(.place(places[$0])) }) { n in
                            self.state.doneBytes += n
                            self.state.folders[folder]?.doneBytes += n
                            self.progress(self.state)
                        }
                        if items[g][i].hash == nil { items[g][i].hash = r.hash; items[g][i].source = r.source }
                        if places[0] > 0 { result.backupOrigins.insert(origin) }
                        for (t, outcome) in zip(targets, r.copies) {
                            switch outcome {
                            case .success(let stamp):
                                items[g][i].made.insert(t.place)
                                if verify { items[g][i].proofs[t.place] = .init(url: t.url, stamp: stamp) }
                                exists(g, i, t.place, t.url)
                            case .failure(let error): fail(item, t.place, error)
                            }
                        }
                        done = true
                    } catch is CancellationError { return false }
                    catch let error as SourceError {
                        last = error.reason
                        if isLost(origin, last, item) { result.lostOrigins.insert(origin) }
                        state.doneBytes = before
                        state.folders[folder]?.doneBytes = folderBefore
                        continue
                    } catch {
                        // Every target failed. Another source would not help.
                        for p in places { fail(item, p, error) }
                        done = true
                    }
                    break
                }
                if !done {
                    items[g][i].unreadable = true
                    if places.contains(0) { result.failures.append(FileFailure(path: file.relativePath, reason: FileFailure.reading + describe(last))) }
                    else { for p in item.places where p > 0 && items[g][i].urls[p] == nil { fail(item, p, last, reading: true) } }
                }
            }
            state.doneBytes = before + file.size * passes
            state.folders[folder]?.doneBytes = folderBefore + file.size * passes
            state.folders[folder]?.doneFiles += 1
            state.doneFiles += 1
            progress(state)
            return true
        }

        private func fail(_ item: Item, _ place: Int, _ error: Error, reading: Bool = false) {
            result.failures.append(FileFailure(path: item.file.relativePath, reason: (place > 0 ? FileFailure.backup : "") + (reading ? FileFailure.reading : "") + describe(error), place: place > 0 ? item.plan.backups[place - 1].path : nil))
        }

        /// Copies that may not survive a power failure prove nothing, so no original may go.
        private func settle(_ places: [Int]) {
            for p in places {
                do { try FileIO.settle(folders[p] ?? []) } catch {
                    for g in items.indices { for i in items[g].indices { items[g][i].proofs[p] = nil } }
                    let path = p > 0 ? plan.first?.files.first?.backups[p - 1].path : nil
                    result.failures.append(FileFailure(path: folders[p]?.sorted().first ?? "", reason: (p > 0 ? FileFailure.backup : "") + describe(error), place: path))
                }
            }
        }
    }

    /// The file could not be read. Its targets are fine.
    struct SourceError: Error { let reason: Error }

    /// Reads the file once and writes it to every target. A target that fails does not stop the others.
    /// Throws `SourceError` if the source is the problem, and any other error if no target is left.
    /// - Parameter url: a copy to read instead of the card.
    /// - Parameter expected: the checksum of the card file, if it was read before.
    func copyOne(_ file: MediaFile, from url: URL, expecting expected: Data?, to targets: [URL], verify: Bool = true, cancel: CancelToken,
                 timer: ReadTimer? = nil, copyTimer: (Int) -> ReadTimer? = { _ in nil }, progress: (Int64) -> Void) throws -> (source: FileStamp, hash: Data, copies: [Result<FileStamp, Error>]) {
        guard let before = FileStamp(url) else { throw SourceError(reason: FileIOError.posix(ENOENT, url.path)) }
        var errors = [Error?](repeating: nil, count: targets.count)
        for (i, t) in targets.enumerated() {
            do { try FileManager.default.createDirectory(at: t.deletingLastPathComponent(), withIntermediateDirectories: true) } catch { errors[i] = error }
        }
        var open = targets.indices.filter { errors[$0] == nil }
        if open.isEmpty { throw errors[0]! }
        let partials = targets.map { $0.deletingLastPathComponent().appendingPathComponent(".rawkive-\(UUID().uuidString).partial") }
        defer { for p in partials { unlink(p.path) } }
        let read: (hash: Data, errors: [Error?])
        do { read = try FileIO.copy(url, to: open.map { partials[$0] }, cancel: cancel, timer: timer, progress: progress) }
        catch FileIOError.posix(let code, let path) where path == url.path { throw SourceError(reason: FileIOError.posix(code, path)) }
        guard FileStamp(url) == before else { throw SourceError(reason: FileIOError.changedWhileReading) }
        if let expected, expected != read.hash { throw SourceError(reason: FileIOError.wrongSource) }
        for (i, error) in zip(open, read.errors) { errors[i] = error }
        open = open.filter { errors[$0] == nil }
        if verify {
            let share = Int64(open.count), now = open
            for (i, hash) in zip(open, hashes(open.map { partials[$0] }, cancel, timer: { copyTimer(now[$0]) }, { progress($0 / share) })) {
                switch hash {
                case .success(let h): if h != read.hash { errors[i] = FileIOError.mismatch }
                case .failure(let e): errors[i] = e
                }
            }
            if let stopped = errors.first(where: { $0 is CancellationError }) ?? nil { throw stopped }
        }
        var dates: [FileAttributeKey: Any] = [.modificationDate: file.modified]
        if let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate { dates[.creationDate] = created }
        return (before, read.hash, targets.indices.map { i in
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
    private func hashes(_ urls: [URL], _ cancel: CancelToken, timer: (Int) -> ReadTimer? = { _ in nil }, _ progress: (Int64) -> Void = { _ in }) -> [Result<Data, Error>] {
        var results = [Result<Data, Error>](repeating: .failure(FileIOError.mismatch), count: urls.count)
        if urls.isEmpty { return results }
        let lock = NSLock(), timers = urls.indices.map(timer)
        FileIO.each(urls.count) { i in
            let r = Result { try FileIO.hash(urls[i], cancel: cancel, timer: timers[i]) { n in lock.withLock { progress(n) } } }
            lock.withLock { results[i] = r }
        }
        return results
    }

    /// Full comparison with several copies, reading the card once. Nil for a copy that differs.
    func compare(_ file: MediaFile, _ copies: [URL], _ cancel: CancelToken) throws -> (source: FileStamp, hash: Data?, copies: [FileStamp?]) {
        guard let source = FileStamp(file.url) else { throw FileIOError.posix(ENOENT, file.url.path) }
        let before = copies.map { FileStamp($0) }
        let open = copies.indices.filter { before[$0]?.size == source.size && !FileIO.isDataless(copies[$0]) }
        var good = [FileStamp?](repeating: nil, count: copies.count)
        if open.isEmpty { return (source, nil, good) }
        let all = hashes([file.url] + open.map { copies[$0] }, cancel)
        let own = try all[0].get()
        for (i, hash) in zip(open, all.dropFirst()) where (try? hash.get()) == own && FileStamp(copies[i]) == before[i] { good[i] = before[i] }
        try cancel.check()
        guard FileStamp(file.url) == source else { throw FileIOError.changedWhileReading }
        return (source, own, good)
    }

    /// Compares copies with a checksum that is already known, so the card is not needed.
    private func compare(_ hash: Data, size: Int64, _ copies: [URL], _ cancel: CancelToken) throws -> [FileStamp?] {
        let before = copies.map { FileStamp($0) }
        let open = copies.indices.filter { before[$0]?.size == size && !FileIO.isDataless(copies[$0]) }
        var good = [FileStamp?](repeating: nil, count: copies.count)
        for (i, found) in zip(open, hashes(open.map { copies[$0] }, cancel)) where (try? found.get()) == hash && FileStamp(copies[i]) == before[i] { good[i] = before[i] }
        try cancel.check()
        return good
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
    case FileIOError.mismatch, FileIOError.wrongSource: return "checksum mismatch"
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

extension Array where Element == [String: String] {
    /// Nothing is known about places that are not listed.
    func at(_ i: Int) -> [String: String] { indices.contains(i) ? self[i] : [:] }
}
