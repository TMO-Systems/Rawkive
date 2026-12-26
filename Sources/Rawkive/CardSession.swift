import AppKit
import RawkiveCore
import SwiftUI

struct Volume: Hashable {
    let url: URL
    let name: String
    let id: String
    let readOnly: Bool
    let isCard: Bool

    /// Nil for the system disk, network drives and other volumes that cannot be ejected.
    init?(_ url: URL) {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeUUIDStringKey, .volumeIsReadOnlyKey, .volumeIsEjectableKey,
                                         .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey, .volumeTotalCapacityKey]
        guard let v = try? url.resourceValues(forKeys: keys), v.volumeIsLocal == true, v.volumeIsRootFileSystem != true,
              v.volumeIsEjectable == true || v.volumeIsRemovable == true else { return nil }
        self.url = url
        name = v.volumeName ?? url.lastPathComponent
        id = v.volumeUUIDString ?? "\(name)-\(v.volumeTotalCapacity ?? 0)"
        readOnly = v.volumeIsReadOnly ?? false
        isCard = CardScanner.looksLikeCameraCard(url)
    }
}

/// Everything that belongs to one inserted card.
@MainActor @Observable
final class CardSession: Identifiable {
    enum Phase: Equatable { case scanning, ready, copying, deleting, comparing, failed(String) }

    let id = UUID()
    let volume: Volume
    unowned let model: AppModel
    var mounted = true
    var phase: Phase = .scanning
    var contents: CardContents?
    /// A working copy. Changes apply to this run only unless they are saved.
    var job: Profile { didSet { if job != oldValue { check(counts: affectsCount(oldValue)) } } }
    var project = "" { didSet { if project != oldValue { askingForName = false; check(after: 0.2, counts: false) } } }
    /// Set if the user picked a project folder that already exists.
    var existingProject: String? { didSet { if existingProject != oldValue { askingForName = false; check(counts: false) } } }
    /// Set when an import was started without the project name that the template needs.
    private(set) var askingForName = false
    /// Room on the drives this import goes to.
    private(set) var space: [DriveSpace] = []
    var newFiles = 0
    var newBytes: Int64 = 0
    var progress = WorkProgress()
    var result: CopyResult?
    var deletion: CleanResult?
    var comparison: CompareResult?
    /// The folders of the last full comparison.
    private(set) var comparedFolders: [String] = []
    var message: String?
    private(set) var paused = false
    private(set) var clock = WorkClock()
    /// Folders the template creates without filling them.
    private(set) var emptyFolders: [String] = []
    /// What each target folder is called on screen, by path.
    private(set) var labels: [String: String] = [:]
    /// The project folders of this import. Several if file types go to different places.
    private(set) var homes: [URL] = []
    /// Files this template skips because they are already there, with their copies.
    private(set) var skipped: [String: String] = [:]
    /// Files whose first copy is there and that only lack the second one.
    private(set) var onlySecond = 0
    /// The project folders of the second copy.
    private(set) var secondHomes: [URL] = []
    /// How many files go into each folder of each place. The place itself stands for its main folder.
    private(set) var overview: [UUID: [UUID: [MediaCategory: Int]]] = [:]
    /// True while the location is searched for files of this card.
    private(set) var checking = false
    @ObservationIgnored private var listing = FolderListing()
    @ObservationIgnored private var samples = SampleCache()
    /// Copies found in main folders since the card was read.
    @ObservationIgnored private var found: [String: [String: [String]]] = [:]
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    /// The name of the running or finished import. New folders would change the next number.
    private var title: String?
    @ObservationIgnored private var cancel = CancelToken()

    var isBusy: Bool { [.copying, .deleting, .comparing].contains(phase) }
    /// Everything was copied earlier and nothing is to be deleted.
    var nothingToDo: Bool { !checking && newFiles == 0 && contents?.files.contains(where: job.includes) == true && job.skipKnown && !(job.deleteAfterCopy && !volume.readOnly) }
    var isChanged: Bool { model.profiles.first { $0.id == job.id } != job }

    init(volume: Volume, model: AppModel) {
        self.volume = volume; self.model = model; job = model.defaultProfile
        project = model.nextProject; existingProject = model.nextExisting
    }

    func scan(first: Bool) async {
        phase = .scanning
        let url = volume.url, custom = model.settings.customExtensions
        let token = CancelToken()
        cancel = token
        let outcome = await Task.detached { () -> Result<CardContents, Error> in
            Result { try CardScanner.scan(url, custom: custom, cancel: token) }
        }.value
        switch outcome {
        case .success(let c):
            contents = c; found = [:]; samples = SampleCache()
            if first, let picked = model.profiles.first(where: { $0.id == model.pickedProfile }) { job = picked }
            else if first, model.settings.detectProfile, let match = model.profiles.first(where: { $0.autoDevices.contains(c.device) }) { job = match }
            check()
            phase = .ready
        case .failure(let error): phase = .failed(error.localizedDescription)
        }
    }

    // MARK: What is new

    private func affectsCount(_ old: Profile) -> Bool {
        guard let contents else { return false }
        func key(_ p: Profile) -> [AnyHashable] { [KnownCopies.roots(contents, p, cardID: volume.id), p.skipKnown, p.skipAnywhere, p.categories, p.excludedExtensions, p.skipPreviews] }
        return key(old) != key(job)
    }

    /// A drive was connected or removed. What is on it may count now, or no longer.
    func driveChanged(_ url: URL) {
        guard phase == .ready, result == nil else { return }
        found = found.filter { $0.key != url.path && !$0.key.hasPrefix(url.path + "/") }
        check()
    }

    /// Counts again what is new for the current template and where it goes. Searching a large drive can take a while.
    private func check(after delay: Double = 0, counts: Bool = true) {
        checkTask?.cancel()
        guard let contents else { return }
        if counts { checking = true }
        listing = FolderListing()
        let job = job, planner = planner(), id = volume.id, ledger = model.known, before = found, samples = samples, stop = CancelToken()
        checkTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if Task.isCancelled { return }
            let outcome = await withTaskCancellationHandler {
                await Task.detached { () -> (found: [String: [String: [String]]], skipped: [String: String], overview: [UUID: [UUID: [MediaCategory: Int]]], space: [DriveSpace], onlySecond: Int)? in
                    guard let known = try? Self.known(contents, job, id, ledger, before, samples, stop) else { return nil }
                    let skipped = known.skipped
                    // With nothing new, show what importing anyway would do.
                    let all = contents.files.filter(job.includes).allSatisfy { skipped[$0.id] != nil }
                    var overview: [UUID: [UUID: [MediaCategory: Int]]] = [:]
                    let plan = (try? planner.plan(contents)) ?? []
                    for f in plan.flatMap(\.files) where all || skipped[f.file.id] == nil {
                        let place = job.place(for: f.kind).id
                        overview[place, default: [:]][f.route.last ?? place, default: [:]][f.file.category, default: 0] += 1
                    }
                    return (known.found, skipped, overview, (try? CopyEngine().space(plan, known: known.first, knownSecond: known.second)) ?? [], known.first.count - skipped.count)
                }.value
            } onCancel: { stop.cancel() }
            guard let self, !Task.isCancelled, let outcome else { return }
            self.found = outcome.found; self.skipped = outcome.skipped; self.overview = outcome.overview; self.space = outcome.space; self.onlySecond = outcome.onlySecond
            let new = contents.files.filter { job.includes($0) && outcome.skipped[$0.id] == nil }
            self.newFiles = new.count; self.newBytes = new.reduce(0) { $0 + $1.size }
            self.checking = false
        }
    }

    private struct Known: Sendable {
        var found: [String: [String: [String]]] = [:]
        /// Copies by `MediaFile.id`.
        var first: [String: String] = [:], second: [String: String] = [:]
        /// Files that are in every place this template wants them in.
        var skipped: [String: String] = [:]
    }

    private nonisolated static func known(_ contents: CardContents, _ job: Profile, _ id: String, _ ledger: [String: [String]], _ before: [String: [String: [String]]], _ samples: SampleCache, _ stop: CancelToken) throws -> Known {
        var found = before
        if job.skipKnown {
            for root in KnownCopies.roots(contents, job, cardID: id) where found[root.path] == nil && PathPlanner.missingVolume(root) == nil { found[root.path] = try KnownCopies.search(root, for: contents.files, card: contents.root, cancel: stop) }
        }
        let first = try KnownCopies.skipped(contents, job, cardID: id, ledger: ledger, found: found, samples: samples, cancel: stop)
        guard job.second != nil else { return Known(found: found, first: first, second: [:], skipped: first) }
        let second = try KnownCopies.skipped(contents, job, cardID: id, second: true, ledger: ledger, found: found, samples: samples, cancel: stop)
        return Known(found: found, first: first, second: second, skipped: first.filter { second[$0.key] != nil })
    }

    /// Waits until the numbers are right.
    func settle() async { while checking { await checkTask?.value; await Task.yield() } }

    func use(_ profile: Profile) { job = profile }

    // MARK: Destination

    private func planner() -> PathPlanner {
        var p = PathPlanner(profile: job, project: project, device: contents?.device ?? .unknown, cardID: volume.id,
                            fallbackDeviceName: contents?.model ?? (contents?.device ?? .unknown).title, listing: listing)
        p.existingFolder = existingProject
        return p
    }

    /// The places that files of this card go to.
    var usedPlaces: [Place] {
        let found = MediaCategory.recordings.filter { c in job.categories.contains(c) && contents?.files.contains { $0.category == c } != false }
        var used: [Place] = []
        for c in found { let p = job.place(for: c); if !used.contains(where: { $0.id == p.id }) { used.append(p) } }
        return used.isEmpty ? [job.main] : used
    }

    var sample: Sample {
        Sample(project: project, existing: existingProject, camera: contents?.model ?? contents?.device.title ?? "", live: true, date: contents?.groups.first?.date ?? Date(),
               device: contents?.device ?? .unknown, cardID: volume.id, listing: listing)
    }

    /// What this import is called on screen and in the history.
    var projectTitle: String {
        if let title { return title }
        let first = usedPlaces.first { $0.project != nil }
        return first.flatMap { planner().projectFolder($0) } ?? URL(fileURLWithPath: job.basePath).lastPathComponent
    }
    var hasProject: Bool { usedPlaces.contains { $0.project != nil } }

    /// One example path per file type, or why copying is not possible.
    var preview: (paths: [String], problem: String?) {
        guard var sample = contents else { return ([], nil) }
        var seen = Set<MediaCategory>()
        sample.groups = sample.groups.filter { g in g.lead.map { job.includes($0) && seen.insert($0.category).inserted } ?? false }
        do {
            let plan = try planner().plan(sample)
            return (plan.compactMap { p in p.files.first { $0.file.id == p.group.lead?.id }?.url(suffix: 0).path }.map(shortPath), plan.isEmpty ? L("Nothing selected to copy.", "Nichts zum Kopieren ausgewählt.") : nil)
        } catch { return ([], explain(error)) }
    }

    /// The state of each target folder, in the order of the template.
    var rows: [FolderRow] {
        var merged: [String: FolderProgress] = [:]
        // A project sorted by day has the same type folder several times.
        for (path, p) in progress.folders {
            let name = labels[path] ?? URL(fileURLWithPath: path).lastPathComponent
            let sum = merged[name] ?? FolderProgress()
            merged[name] = FolderProgress(files: sum.files + p.files, doneFiles: sum.doneFiles + p.doneFiles, bytes: sum.bytes + p.bytes, doneBytes: sum.doneBytes + p.doneBytes)
        }
        for name in emptyFolders where merged[name] == nil { merged[name] = FolderProgress() }
        let order = (job.places.flatMap { $0.folders.flat() } + job.folders.flat()).map(\.node.name)
        func place(_ row: FolderRow) -> Int { row.name.components(separatedBy: " › ").last.flatMap(order.firstIndex) ?? order.count }
        return merged.map { FolderRow(name: $0.key, progress: $0.value) }.sorted { (place($0), $0.name) < (place($1), $1.name) }
    }

    func explain(_ error: Error) -> String {
        switch error {
        case PlanError.noDestination(let c): L("No folder chosen for \(c.title).", "Für \(c.title) ist kein Zielordner gewählt.")
        case PlanError.notConnected(let drive): L("The drive “\(drive)” is not connected.", "Das Laufwerk „\(drive)“ ist nicht verbunden.")
        case PlanError.secondNotConnected(let drive): L("The drive “\(drive)” for the second copy is not connected.", "Das Laufwerk „\(drive)“ für die zweite Kopie ist nicht verbunden.")
        case PlanError.secondOverlaps: L("The second copy needs a folder of its own, outside the location of the first one.", "Die zweite Kopie braucht einen eigenen Ordner außerhalb des ersten Speicherorts.")
        case PlanError.protected: L("This folder belongs to the system or to an app. Please choose another one.", "Dieser Ordner gehört zum System oder zu einer App. Bitte wähle einen anderen.")
        case PlanError.destinationOnCard: L("The destination is on the card itself.", "Das Ziel liegt auf der Karte selbst.")
        case let e as NotEnoughSpace: L("Not enough space: \(bytes(e.needed)) needed, \(bytes(e.available)) free.", "Zu wenig Speicherplatz: \(bytes(e.needed)) nötig, \(bytes(e.available)) frei.")
        default: error.localizedDescription
        }
    }

    // MARK: Actions

    /// The main folders of this template.
    var mainFolders: [String] { Set(usedPlaces.map { $0.path.isEmpty ? job.basePath : $0.path }).filter { !$0.isEmpty }.sorted() }

    /// The drive of the second copy, if it is not connected.
    var missingSecond: String? { job.second.flatMap { PathPlanner.missingVolume($0) } }

    /// Bytes per second of this import. Nil until there is enough to go by.
    var speed: Int64? {
        let t = clock.elapsed, done = progress.freshBytes
        return t > 1 && done > 0 ? Int64(Double(done) / t) : nil
    }

    func openFolders(with app: URL) {
        let found = homes.filter { FileManager.default.fileExists(atPath: $0.path) }
        NSWorkspace.shared.open(found, withApplicationAt: app, configuration: .init()) { [weak self] _, error in
            guard let text = error?.localizedDescription else { return }
            Task { @MainActor in self?.message = text }
        }
    }

    func openFolders() { for h in homes where FileManager.default.fileExists(atPath: h.path) { NSWorkspace.shared.open(h) } }

    func stop() { cancel.cancel(); paused = false }

    func togglePause() {
        paused.toggle()
        if paused { cancel.pause(); clock.pause() } else { cancel.resume(); clock.resume() }
    }

    /// Back to the start of this card, or on to the next one.
    func finish() {
        result = nil; deletion = nil; message = nil; title = nil
        if !mounted { model.dismiss(self) }
    }

    private func reporter() -> (WorkProgress) -> Void {
        let limiter = Limiter()
        return { [weak self] p in
            guard limiter.ready() || p.doneFiles == p.totalFiles else { return }
            Task { @MainActor in self?.progress = p }
        }
    }

    /// The template wants a project name, but there is none.
    var needsName: Bool { hasProject && existingProject == nil && PathPlanner.clean(project) == nil }

    /// Starts the import, or first asks for the missing project name.
    func start(again: Bool = false) async {
        if needsName { askingForName = true } else { await copy(again: again) }
    }

    /// - Parameter again: also copies what is already there.
    func copy(again: Bool = false) async {
        guard phase == .ready, let contents else { return }
        askingForName = false; phase = .copying; message = nil; result = nil; deletion = nil; comparison = nil; progress = WorkProgress(); paused = false; clock = WorkClock(); emptyFolders = []; labels = [:]; homes = []; secondHomes = []; title = nil; listing = FolderListing()
        let token = CancelToken(); cancel = token
        let job = job, planner = planner(), report = reporter()
        let ledger = model.known, before = found, samples = samples, id = volume.id, folder = needsName || !hasProject ? nil : projectTitle
        let remove = job.deleteAfterCopy && !volume.readOnly
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying a card")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        // Nothing is deleted without a comparison.
        let verify = job.verifyCopies || remove

        let outcome = await Task.detached { () -> Result<(CopyResult, [PlannedGroup], [String]), Error> in
            Result {
                let known = again ? Known() : try Self.known(contents, job, id, ledger, before, samples, token)
                let plan = try planner.plan(contents)
                try CopyEngine().checkSpace(plan, known: known.first, knownSecond: known.second)
                let empty = planner.emptyFolders(plan)
                try CopyEngine().create(empty + planner.emptyFolders(plan, second: true))
                let planned = plan.flatMap(\.files)
                let first = planned.first { $0.file.category != .sidecar }?.home
                let names = empty.map { f in planned.compactMap(\.home).first { f.path.hasPrefix($0.path + "/") }.map { f.path.dropFirst($0.path.count + 1).replacingOccurrences(of: "/", with: " › ") } ?? f.lastPathComponent }
                let labels = Dictionary(planned.map { ($0.folder.path, $0.typeFolder ?? $0.kind.kindTitle) }, uniquingKeysWith: { a, b in a == b ? a : a + ", " + b })
                let homes = Set(planned.compactMap(\.home)).sorted { $0.path < $1.path }
                let second = Set(planned.compactMap(\.secondHome)).sorted { $0.path < $1.path }
                Task { @MainActor [weak self] in self?.secondHomes = second; self?.emptyFolders = names; self?.labels = labels; self?.homes = homes; self?.title = first?.lastPathComponent }
                return (CopyEngine().run(plan, known: known.first, knownSecond: known.second, verifyKnown: remove, verify: verify, cancel: token, progress: report), plan, names)
            }
        }.value

        clock.stop(); paused = false
        switch outcome {
        case .failure(let error):
            if !(error is CancellationError) { message = explain(error) }
            phase = .ready
        case .success((var copied, let plan, _)):
            // A card with damaged folders may hold more than was copied.
            copied.unreadable = contents.unreadable
            result = copied
            model.remember(copied.copies)
            if copied.isComplete { model.startOver(project: folder == nil ? nil : title ?? folder) }
            // Deleting needs a run without any problem.
            if remove, copied.isComplete {
                phase = .deleting
                await delete(CardCleaner.removable(after: copied, plan: plan))
            }
            model.log(HistoryEntry(kind: .copy, card: volume.name, profile: job.name, project: projectTitle, copied: copied.copied,
                                   alreadyThere: copied.alreadyThere, deleted: deletion?.deleted ?? 0, bytes: copied.copiedBytes,
                                   folders: copied.folders.sorted(), failures: copied.problems + (deletion?.kept ?? []), cancelled: copied.cancelled))
            let ejecting = job.ejectAfterCopy && copied.isComplete
            if !ejecting { await scan(first: false) } else { phase = .ready; await eject() }
            model.notify(title: volume.name, text: copied.isComplete
                ? (verify ? L("\(copied.copied) files copied and verified.", "\(copied.copied) Dateien kopiert und geprüft.") : L("\(copied.copied) files copied.", "\(copied.copied) Dateien kopiert."))
                : L("Copying did not finish completely.", "Nicht alles konnte kopiert werden."))
        }
    }

    private func delete(_ pairs: [VerifiedPair]) async {
        let root = volume.url
        deletion = await Task.detached { CardCleaner.delete(pairs, cardRoot: root) }.value
    }

    /// - Parameter second: the folder of the second copy. Every file then has to be in both.
    func compare(with folders: [String], second: URL? = nil) async {
        guard phase == .ready, let contents else { return }
        comparedFolders = folders + (second.map { [$0.path] } ?? []); phase = .comparing; message = nil; comparison = nil; result = nil; deletion = nil; title = nil; progress = WorkProgress()
        let token = CancelToken(); cancel = token
        let report = reporter(), urls = folders.map { URL(fileURLWithPath: $0) }
        let outcome = await Task.detached { Result { try CardCleaner.compare(contents, with: urls, second: second, cancel: token, progress: report) } }.value
        switch outcome {
        case .success(let r): comparison = r
        case .failure(let error): if !(error is CancellationError) { message = explain(error) }
        }
        phase = .ready
    }

    func deleteCompared() async {
        guard phase == .ready, let pairs = comparison?.removable, !pairs.isEmpty else { return }
        phase = .deleting
        await delete(pairs)
        comparison = nil
        if let d = deletion {
            model.log(HistoryEntry(kind: .clean, card: volume.name, deleted: d.deleted, bytes: d.deletedBytes, failures: d.kept))
        }
        await scan(first: false)
    }

    func eject() async {
        let url = volume.url
        let error = await Task.detached { () -> String? in
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url); return nil } catch { return error.localizedDescription }
        }.value
        if let error { message = L("Could not eject: \(error)", "Auswerfen nicht möglich: \(error)"); await scan(first: false) }
    }

    /// True only if every single file on the card has a copy compared in this run.
    var everythingVerified: Bool {
        guard let result, result.isComplete, let contents else { return false }
        return deletion == nil && contents.unknownFiles.isEmpty && contents.unreadable.isEmpty && !contents.files.isEmpty
            && Set(result.verified.map(\.source.id)).isSuperset(of: contents.files.map(\.id))
    }
}

struct FolderRow: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let progress: FolderProgress
    var isFull: Bool { progress.files > 0 && progress.doneFiles >= progress.files }
    var fraction: Double { progress.bytes > 0 ? min(1, Double(progress.doneBytes) / Double(progress.bytes)) : isFull ? 1 : 0 }
}

/// Measures how long the work took, without pauses.
struct WorkClock: Equatable {
    private var start = Date()
    private var idle: TimeInterval = 0
    private var halted: Date?

    mutating func pause() { if halted == nil { halted = Date() } }
    mutating func resume() { if let h = halted { idle += Date().timeIntervalSince(h); halted = nil } }
    mutating func stop() { pause() }
    var elapsed: TimeInterval { max(0, (halted ?? Date()).timeIntervalSince(start) - idle) }

    /// Nil until there is enough to go by.
    func remaining(_ fraction: Double) -> TimeInterval? {
        guard fraction > 0.01, elapsed > 1 else { return nil }
        return elapsed * (1 - fraction) / fraction
    }
}

func duration(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d h", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d min", s / 60, s % 60)
}

/// Project folders that a template would find in its folders.
func existingProjects(_ p: Profile) -> [String] {
    let roots = Set(([p.main] + p.places).filter { $0.folders.contains { $0.contains(.project) } }.map { $0.path.isEmpty ? p.basePath : $0.path }.filter { !$0.isEmpty })
    let found = roots.flatMap { (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0), includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] }
    return Set(found.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(\.lastPathComponent)).sorted(by: >)
}

/// Keeps progress updates to about ten per second.
final class Limiter: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func ready() -> Bool {
        lock.withLock {
            guard Date().timeIntervalSince(last) > 0.1 else { return false }
            last = Date(); return true
        }
    }
}

func shortPath(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

extension CardSession {
    /// Where the second copy is, or how much of it is missing. Nil if none was wanted.
    func secondState(_ r: CopyResult) -> String? {
        guard job.second != nil else { return nil }
        if r.secondFailures > 0 { return L("missing for \(files(r.secondFailures))", r.secondFailures == 1 ? "fehlt bei 1 Datei" : "fehlt bei \(r.secondFailures) Dateien") }
        return secondHomes.map { shortPath($0.path) }.joined(separator: ", ")
    }
}

extension CopyResult {
    var onlySecondFailed: Bool { !cancelled && unreadable.isEmpty && !failures.isEmpty && failures.count == secondFailures }
    /// Everything the user has to look at.
    var problems: [FileFailure] { failures + unreadable.map { FileFailure(path: $0, reason: L("could not be read", "nicht lesbar")) } }
}
