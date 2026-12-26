import AppKit
import RawkiveCore
import SwiftUI

struct Volume: Hashable {
    let url: URL
    let name: String
    let id: String
    let readOnly: Bool
    let isCard: Bool
    /// macOS does not let Rawkive read it. Treated like a card, so that the reason is shown.
    let blocked: Bool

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
        blocked = CardScanner.isBlocked(url)
        isCard = blocked || CardScanner.looksLikeCameraCard(url)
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
    var contents: CardContents? { didSet { kinds = Set(contents?.files.map(\.category) ?? []) } }
    /// The kinds of files on the card. The screen asks for them often, and a card can have thousands of files.
    private var kinds: Set<MediaCategory> = []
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
    /// What to do in the editor that got the project.
    var editorNote: String?
    var preparing = false
    /// Waits for permission to add the plug-in to Lightroom.
    var asksForPlugIn = false
    /// The user picked the template, so other cards of the same job use it too.
    private(set) var chosen = false
    /// Taken over from an import that was interrupted.
    @ObservationIgnored private var fixedJob: Profile?
    /// Why the last attempt to read, import or compare failed.
    @ObservationIgnored private var lastError: Error?
    /// Asked for the project name on the way to "Import Anyway".
    private var wantsAgain = false
    private(set) var paused = false
    @ObservationIgnored private var reading = false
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
        guard !volume.blocked || !CardScanner.isBlocked(volume.url) else {
            phase = .failed(L("Rawkive is not allowed to read this card. In System Settings, go to Privacy & Security → Files & Folders and allow Rawkive to use removable volumes.", "Rawkive darf diese Karte nicht lesen. Erlaube Rawkive in den Systemeinstellungen unter „Datenschutz & Sicherheit“ → „Dateien & Ordner“ den Zugriff auf Wechselmedien."))
            return
        }
        // A second reading would end later and make a running import look finished.
        guard !reading else { return }
        reading = true
        defer { reading = false }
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
            if first, let fixedJob { job = fixedJob }
            else if first, let picked = model.profiles.first(where: { $0.id == model.pickedProfile }) { job = picked }
            else if first, model.settings.detectProfile, let match = model.profiles.first(where: { $0.autoDevices.contains(c.device) }) { job = match }
            check()
            phase = .ready
        case .failure(let error): lastError = error; phase = .failed(error.localizedDescription)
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

    func use(_ profile: Profile) { job = profile; chosen = true }

    /// The same card again after an interrupted import: goes on in the same project.
    func resume(_ before: CardSession) {
        fixedJob = before.job; chosen = before.chosen
        if before.hasProject, let title = before.title { existingProject = title }
        else { project = before.project; existingProject = before.existingProject }
    }

    /// A template was changed while its card is already inserted.
    func templateChanged(from old: Profile, to new: Profile) {
        guard !isBusy, result == nil, job == old else { return }
        job = new
    }

    // MARK: Destination

    private func planner() -> PathPlanner {
        var p = PathPlanner(profile: job, project: project, device: contents?.device ?? .unknown, cardID: volume.id,
                            fallbackDeviceName: contents?.model ?? (contents?.device ?? .unknown).title, listing: listing)
        p.existingFolder = existingProject
        return p
    }

    /// The places that files of this card go to.
    var usedPlaces: [Place] {
        let found = MediaCategory.recordings.filter { c in job.categories.contains(c) && (contents == nil || kinds.contains(c)) }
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

    /// What keeps this card from being imported, for the report.
    var obstacle: Error? {
        if let lastError { return lastError }
        guard let contents else { return nil }
        do { _ = try planner().plan(contents); return nil } catch { return error }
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
        case let e as FileTooLarge: L("“\(e.drive)” cannot store files larger than \(bytes(e.limit)). Format the drive as exFAT or APFS, or choose another one.", "„\(e.drive)“ kann keine Dateien über \(bytes(e.limit)) speichern. Formatiere das Laufwerk als exFAT oder APFS oder wähle ein anderes.")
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

    func openFolders() { for h in homes where FileManager.default.fileExists(atPath: h.path) { showFolder(h) } }

    func stop() { cancel.cancel(); paused = false }

    func togglePause() {
        paused.toggle()
        if paused { cancel.pause(); clock.pause() } else { cancel.resume(); clock.resume() }
    }

    /// Back to the start of this card, or on to the next one.
    func finish() {
        // What is missing belongs to the same project.
        if result?.isComplete == false, hasProject, let title { existingProject = title }
        result = nil; deletion = nil; message = nil; editorNote = nil; asksForPlugIn = false; title = nil
        if !mounted { model.dismiss(self) }
    }

    /// Copies what an interrupted import left out. Finished files are recognized and skipped.
    func importRest() async { finish(); await start() }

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
        if needsName { askingForName = true; wantsAgain = again } else { await copy(again: again) }
    }

    func startWithoutName() async { await copy(again: wantsAgain) }

    /// - Parameter again: also copies what is already there.
    func copy(again: Bool = false) async {
        guard phase == .ready, let contents else { return }
        askingForName = false; phase = .copying; message = nil; lastError = nil; editorNote = nil; asksForPlugIn = false; result = nil; deletion = nil; comparison = nil; progress = WorkProgress(); paused = false; clock = WorkClock(); emptyFolders = []; labels = [:]; homes = []; secondHomes = []; title = nil; listing = FolderListing()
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
                try CopyEngine().create(empty)
                // A second drive that cannot be written to is reported with its files and does not stop the first copy.
                try? CopyEngine().create(planner.emptyFolders(plan, second: true))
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
            if !(error is CancellationError) { lastError = error; message = explain(error) }
            phase = .ready
        case .success((var copied, let plan, _)):
            // A card with damaged folders may hold more than was copied.
            copied.unreadable = contents.unreadable
            result = copied
            model.remember(copied.copies)
            if copied.isComplete { model.startOver(project: folder == nil ? nil : title ?? folder, text: project, template: chosen ? job.id : nil) }
            // Deleting needs a run without any problem.
            if remove, copied.isComplete {
                phase = .deleting
                await delete(CardCleaner.removable(after: copied, plan: plan))
            }
            model.log(HistoryEntry(kind: .copy, card: volume.name, profile: job.name, project: projectTitle, copied: copied.copied,
                                   alreadyThere: copied.alreadyThere, deleted: deletion?.deleted ?? 0, bytes: copied.copiedBytes,
                                   folders: copied.folders.sorted(), failures: copied.problems + (deletion?.kept ?? []), cancelled: copied.cancelled, seconds: clock.elapsed))
            let ejecting = job.ejectAfterCopy && copied.isComplete
            if !ejecting { await scan(first: false) } else { phase = .ready; await eject() }
            model.notify(title: volume.name, text: copied.isComplete
                ? (verify ? L("Copied and verified: \(files(copied.copied)).", "Kopiert und geprüft: \(files(copied.copied)).") : L("Copied: \(files(copied.copied)).", "Kopiert: \(files(copied.copied))."))
                : L("Copying did not finish completely.", "Nicht alles konnte kopiert werden."))
            announce(copied.isComplete ? L("Import finished", "Import fertig") : L("Import not complete", "Import unvollständig"))
            // With several cards, the project is ready after the last one.
            if copied.isComplete, let editor = job.openIn, model.waitingCards.isEmpty, !model.isBusy { await prepare(editor) }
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
        if let error { message = L("Could not eject: \(error)", "Auswerfen nicht möglich: \(error)"); if phase == .ready { await scan(first: false) } }
    }

    /// Recordings and unknown files that this import left on the card. Previews and other small companions do not count.
    var leftBehind: Int {
        guard let contents else { return 0 }
        return contents.files.filter { !job.includes($0) && $0.category != .sidecar }.count + contents.unknownFiles.count
    }

    /// What to do with the card after an import.
    func cardNote(_ r: CopyResult) -> String {
        if mounted { return everythingVerified ? L("The card is still connected. You can format it in the camera.", "Die Karte ist noch verbunden. Du kannst sie in der Kamera formatieren.") : L("The card is still connected.", "Die Karte ist noch verbunden.") }
        if !r.isComplete { return L("The card is no longer connected. Insert it again, and Rawkive copies only the rest.", "Die Karte ist nicht mehr verbunden. Steck sie wieder ein, dann kopiert Rawkive nur den Rest.") }
        return everythingVerified ? L("You can remove the card now and format it in the camera.", "Du kannst die Karte jetzt entnehmen und in der Kamera formatieren.") : L("You can remove the card now.", "Du kannst die Karte jetzt entnehmen.")
    }

    func resultTitle(_ r: CopyResult) -> String {
        if r.isComplete { return leftBehind > 0 ? L("Selection imported.", "Auswahl importiert.") : L("All in your project.", "Alles im Projekt.") }
        return r.cancelled ? L("Import stopped.", "Import abgebrochen.") : r.onlySecondFailed ? L("Second copy incomplete.", "Zweite Kopie unvollständig.") : L("Not everything was copied.", "Nicht alles kopiert.")
    }

    /// The name of the card, with more detail if another one has the same name.
    var label: String {
        guard model.sessions.contains(where: { $0 !== self && $0.volume.name == volume.name }) else { return volume.name }
        let first = contents?.groups.map(\.date).min().map { $0.formatted(date: .numeric, time: .shortened) }
        return [volume.name, contents?.model, first].compactMap { $0 }.joined(separator: " · ")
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
    let found = roots.flatMap { (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0), includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles)) ?? [] }
    return Set(found.filter { u in (try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } ?? false }.map(\.lastPathComponent)).sorted(by: >)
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

/// Tells people who use VoiceOver what happened without them asking.
@MainActor func announce(_ text: String) {
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}

/// Warns before a card is formatted that still holds the only copy of something.
struct LeftBehindNote: View {
    let session: CardSession
    var body: some View {
        let n = session.leftBehind
        if n > 0 {
            Notice(text: L("\(files(n)) not imported and only on the card. Do not format it yet.", n == 1 ? "1 Datei ist nicht importiert und nur auf der Karte. Formatiere sie noch nicht." : "\(n) Dateien sind nicht importiert und nur auf der Karte. Formatiere sie noch nicht."), icon: "exclamationmark.triangle.fill")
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
