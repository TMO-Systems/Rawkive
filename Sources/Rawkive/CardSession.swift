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
    var contents: CardContents? { didSet { kinds = Set(contents?.files.map(\.category) ?? []); choose() } }
    /// The kinds of files on the card. The screen asks for them often, and a card can have thousands of files.
    private var kinds: Set<MediaCategory> = []
    /// A working copy. Changes apply to this run only unless they are saved.
    var job: Profile { didSet { if job != oldValue { choose(); check(counts: affectsCount(oldValue)) } } }
    /// Days that the user picked for this import. Nil for what the template says.
    var pickedDays: Set<String>? { didSet { if pickedDays != oldValue { choose(); check() } } }
    /// The part of the card that is imported.
    private(set) var wanted: CardContents?
    /// The days on the card with the number of their files, the oldest first.
    private(set) var days: [(day: String, files: Int)] = []
    /// Files that were protected in the camera, with those that belong to them.
    private(set) var protectedFiles = 0
    /// What goes along, see `mark`. The second one belongs to the running or finished import, because the newest day can be another one afterwards.
    private var wantedMarks: Set<String> = []
    private var importedMarks: Set<String> = []
    /// Originals that stayed because they were protected in the camera.
    private(set) var keptProtected = 0
    /// The folder of this card in the project and what is in it, if the card stays as it is.
    private(set) var cardTree: (name: String?, folders: [(name: String, files: Int)])?
    var project = "" { didSet { if project != oldValue { askingForName = false; check(after: 0.2, counts: false) } } }
    /// Set if the user picked a project folder that already exists.
    var existingProject: String? { didSet { if existingProject != oldValue { askingForName = false; check(counts: false) } } }
    /// Set when an import was started without the project name that the template needs.
    private(set) var askingForName = false
    /// Set when an import was started that would delete protected originals.
    private(set) var askingAboutProtected = false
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
    /// Files that are in the main place and only lack a backup.
    private(set) var onlyBackups = 0
    /// Skipped files that are only in the cloud, so nobody can compare them without a download.
    private(set) var inCloud = 0
    /// Originals that went although their copy is only in the cloud and was not checked.
    private(set) var deletedUnread = 0
    /// Backups that this import leaves out, because their drive is missing.
    private(set) var leftOut: Set<UUID> = [] { didSet { if leftOut != oldValue { choose(); check() } } }
    /// The backups of the running or finished import and their project folders.
    private(set) var backupHomes: [(place: BackupPlace, folders: [URL])] = []
    /// Backups that the running or finished import left out.
    private(set) var missedBackups: [BackupPlace] = []
    /// Originals go at the end of the running import, so the card has to stay.
    private(set) var removes = false
    private(set) var releasing = false
    @ObservationIgnored private var use = CardUse()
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
    var nothingToDo: Bool { !checking && newFiles == 0 && wanted?.files.contains(where: job.includes) == true && job.skipKnown && !deletes }
    /// Originals only go if every backup of the template is there.
    var deletes: Bool { job.deleteAfterCopy && !volume.readOnly && !leavesOut }
    /// The choice about copies in the cloud matters for this card.
    var asksAboutCloud: Bool { job.deleteAfterCopy && !volume.readOnly && !leavesOut && (inCloud > 0 || mainInCloud || job.deleteInCloud) }
    /// The choice about protected originals matters for this card.
    var asksForProtected: Bool { deletes && (protectedChosen > 0 || job.deleteProtected) }
    var leavesOut: Bool { job.backups.contains { leftOut.contains($0.id) } }
    /// The template without the backups that this import leaves out.
    var active: Profile { var p = job; p.backups.removeAll { $0.path.isEmpty || leftOut.contains($0.id) }; return p }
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

    /// Files by place, size and time, others by their place.
    private func mark(_ f: MediaFile) -> String { f.relativePath + "|" + f.ledgerKey }

    /// Finds out which part of the card is imported.
    private func choose() {
        askingAboutProtected = false
        guard let contents else { wanted = nil; wantedMarks = []; days = []; protectedFiles = 0; return }
        let p = active, part = contents.chosen(p, days: pickedDays)
        let extras = part.files.filter(\.isExtra) + (p.takesExtras ? part.extras : [])
        wanted = part
        wantedMarks = Set(part.files.filter { p.includes($0) }.map(mark)).union(extras.filter(p.includes).map(\.relativePath))
        days = contents.days(p)
        protectedFiles = contents.groups.filter(\.isProtected).flatMap(\.files).filter(p.includes).count
    }

    /// Files of this import that were protected in the camera, with those that belong to them.
    var protectedChosen: Int { wanted?.groups.filter(\.isProtected).flatMap(\.files).filter(job.includes).count ?? 0 }
    /// Only a part of the recordings was chosen, for this import or in the template.
    var isPart: Bool { pickedDays != nil || job.isPartial }
    /// Files that Rawkive knows and that do not go along, also previews.
    var notChosen: Int { contents?.files.filter { !wantedMarks.contains(mark($0)) }.count ?? 0 }
    /// Everything on the card that Rawkive knows or takes along.
    var total: Int { (contents?.files.count ?? 0) + (wanted?.files.filter(\.isExtra).count ?? 0) }
    /// Files that nobody knows and that do not go along.
    var unknownLeft: Int { contents?.unknownFiles.filter { !wantedMarks.contains($0) }.count ?? 0 }
    var notChosenText: String {
        isPart ? L("Not selected: \(files(notChosen))", "Nicht ausgewählt: \(files(notChosen))") : L("Not part of this template: \(files(notChosen))", "Nicht in dieser Vorlage: \(files(notChosen))")
    }
    /// Files that are missing in a copy that looks like the whole card.
    var missingInCard: Int { job.layout == .card || isPart && active.backups.contains { $0.layout == .card } ? notChosen + unknownLeft : 0 }

    private func affectsCount(_ old: Profile) -> Bool {
        guard let contents = wanted else { return false }
        func key(_ p: Profile) -> [AnyHashable] { [KnownCopies.roots(contents, p, cardID: volume.id), p.skipKnown, p.skipAnywhere, p.categories, p.excludedExtensions, p.skipPreviews, p.skipThumbnails, p.layout, p.wholeCard, p.days, p.onlyProtected] }
        return key(old) != key(job)
    }

    /// A drive was connected or removed. What is on it may count now, or no longer.
    func driveChanged(_ url: URL) {
        guard phase == .ready, result == nil else { return }
        found = found.filter { $0.key != url.path && !$0.key.hasPrefix(url.path + "/") }
        // It is there after all.
        leftOut = leftOut.filter { id in job.backups.contains { $0.id == id && PathPlanner.missingVolume($0.url) != nil } }
        check()
    }

    /// Counts again what is new for the current template and where it goes. Searching a large drive can take a while.
    private func check(after delay: Double = 0, counts: Bool = true) {
        checkTask?.cancel()
        guard let contents = wanted, let all = self.contents else { return }
        if counts { checking = true }
        listing = FolderListing()
        let job = active, planner = planner(), id = volume.id, ledger = model.known, model = model, before = found, samples = samples, stop = CancelToken()
        checkTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if Task.isCancelled { return }
            let book = await model.fingerprints()
            let outcome = await withTaskCancellationHandler {
                await Task.detached { () -> (found: [String: [String: [String]]], skipped: [String: String], overview: [UUID: [UUID: [MediaCategory: Int]]], space: [DriveSpace], onlyBackups: Int, inCloud: Int, tree: (name: String?, folders: [(name: String, files: Int)])?)? in
                    guard let known = try? Self.known(contents, all, job, id, ledger, before, samples, book, stop) else { return nil }
                    let skipped = known.skipped
                    // With nothing new, show what importing anyway would do.
                    let nothingNew = contents.files.filter(job.includes).allSatisfy { skipped[$0.id] != nil }
                    var overview: [UUID: [UUID: [MediaCategory: Int]]] = [:]
                    let plan = (try? planner.plan(contents)) ?? []
                    for f in plan.flatMap(\.files) where nothingNew || skipped[f.file.id] == nil {
                        let place = job.place(for: f.kind).id
                        overview[place, default: [:]][f.route.last ?? place, default: [:]][f.file.category, default: 0] += 1
                    }
                    var tree: (name: String?, folders: [(name: String, files: Int)])?
                    if job.layout == .card, let first = plan.first?.files.first, let home = first.home {
                        let depth = first.file.relativePath.split(separator: "/").count - 1
                        let card = (0..<depth).reduce(first.folder) { u, _ in u.deletingLastPathComponent() }
                        var folders: [String: Int] = [:]
                        for f in plan.flatMap(\.files) where nothingNew || skipped[f.file.id] == nil { folders[f.typeFolder ?? "", default: 0] += 1 }
                        tree = (card.standardizedFileURL.path == home.standardizedFileURL.path ? nil : card.lastPathComponent, folders.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
                    }
                    return (known.found, skipped, overview, (try? CopyEngine().space(plan, known: known.first, backups: known.backups)) ?? [], known.first.count - skipped.count, known.inCloud, tree)
                }.value
            } onCancel: { stop.cancel() }
            guard let self, !Task.isCancelled, let outcome else { return }
            self.found = outcome.found; self.skipped = outcome.skipped; self.overview = outcome.overview; self.space = outcome.space; self.onlyBackups = outcome.onlyBackups; self.inCloud = outcome.inCloud; self.cardTree = outcome.tree
            let new = contents.files.filter { job.includes($0) && outcome.skipped[$0.id] == nil }
            self.newFiles = new.count; self.newBytes = new.reduce(0) { $0 + $1.size }
            self.checking = false
        }
    }

    private struct Known: Sendable {
        var found: [String: [String: [String]]] = [:]
        /// Copies by `MediaFile.id`.
        var first: [String: String] = [:], backups: [[String: String]] = []
        /// Files that are in every place this template wants them in.
        var skipped: [String: String] = [:]
        var inCloud = 0
    }

    private nonisolated static func known(_ contents: CardContents, _ all: CardContents, _ job: Profile, _ id: String, _ ledger: [String: [String]], _ before: [String: [String: [String]]], _ samples: SampleCache, _ book: FingerprintBook, _ stop: CancelToken) throws -> Known {
        var found = before
        if job.skipKnown {
            for root in KnownCopies.roots(contents, job, cardID: id) where found[root.path] == nil && PathPlanner.missingVolume(root) == nil { found[root.path] = try KnownCopies.search(root, for: all.files + all.extras, card: contents.root, book: book, cancel: stop) }
        }
        let first = try KnownCopies.skipped(contents, job, cardID: id, ledger: ledger, found: found, samples: samples, cancel: stop)
        let backups = try job.backups.map { try KnownCopies.skipped(contents, job, cardID: id, in: $0, ledger: ledger, found: found, samples: samples, cancel: stop) }
        let skipped = first.filter { f in backups.allSatisfy { $0[f.key] != nil } }
        return Known(found: found, first: first, backups: backups, skipped: skipped, inCloud: KnownCopies.inCloud(skipped.keys, [first] + backups))
    }

    /// Waits until the numbers are right.
    func settle() async { while checking { await checkTask?.value; await Task.yield() } }

    func use(_ profile: Profile) { pickedDays = nil; job = profile; chosen = true }

    /// The same card again after an interrupted import: goes on in the same project.
    func resume(_ before: CardSession) {
        fixedJob = before.job; chosen = before.chosen; pickedDays = before.pickedDays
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
        var p = PathPlanner(profile: active, project: project, device: contents?.device ?? .unknown, cardID: volume.id,
                            fallbackDeviceName: contents?.model ?? (contents?.device ?? .unknown).title, listing: listing)
        p.existingFolder = existingProject; p.cardName = volume.name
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
        guard var sample = wanted else { return ([], nil) }
        var seen = Set<MediaCategory>()
        sample.groups = sample.groups.filter { g in g.lead.map { job.includes($0) && seen.insert($0.category).inserted } ?? false }
        do {
            let plan = try planner().plan(sample)
            return (plan.compactMap { p in p.files.first { $0.file.id == p.group.lead?.id }?.url(suffix: 0).path }.map(shortPath), plan.isEmpty ? nothingChosen : nil)
        } catch { return ([], explain(error)) }
    }

    private var nothingChosen: String {
        if pickedDays?.isEmpty == true { return L("Choose at least one day.", "Wähle mindestens einen Tag.") }
        if job.onlyProtected, protectedFiles == 0 { return L("Nothing on this card was protected in the camera.", "Auf dieser Karte ist nichts in der Kamera geschützt.") }
        return isPart ? L("There are no recordings for this selection on the card.", "Für diese Auswahl gibt es keine Aufnahmen auf der Karte.") : L("Nothing selected to copy.", "Nichts zum Kopieren ausgewählt.")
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
        case PlanError.backupNotConnected(let drive): L("The drive “\(drive)” for a backup is not connected.", "Das Laufwerk „\(drive)“ für ein Backup ist nicht verbunden.")
        case PlanError.backupOverlaps: L("Every backup needs a folder of its own, outside the main place and the other backups.", "Jedes Backup braucht einen eigenen Ordner, außerhalb des Hauptorts und der anderen Backups.")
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

    /// Backups whose drive is not connected and that are still wanted.
    var missingBackups: [BackupPlace] { active.backups.filter { PathPlanner.missingVolume($0.url) != nil } }
    /// For the day a drive was left at home. The template stays as it is, and the originals stay on the card.
    func leaveOut(_ b: BackupPlace) { leftOut.insert(b.id) }

    /// The main place is a cloud folder. Rawkive checks the copy on this Mac and not the upload.
    var mainInCloud: Bool { mainFolders.contains { KnownCopies.isCloud(URL(fileURLWithPath: $0)) } }

    /// The rest of the backups can be made without the card.
    var cardFree: Bool { phase == .copying && progress.cardFree && mounted && !removes }

    /// Takes the card out while the backups go on from a checked copy.
    func releaseCard() async {
        guard cardFree, !releasing else { return }
        releasing = true
        defer { releasing = false }
        let use = use
        use.release()
        while !use.isFree { try? await Task.sleep(for: .milliseconds(50)) }
        await eject()
    }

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
        let r = result
        if r?.isComplete == false, hasProject, let title { existingProject = title }
        result = nil; deletion = nil; message = nil; title = nil
        if r?.isComplete == true { leftOut = []; pickedDays = nil }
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
        wantsAgain = again
        if needsName { askingForName = true } else { await startNamed() }
    }

    func startWithoutName() async { await startNamed() }

    /// Protected originals only go after a warning, unless the user turned it off.
    private func startNamed() async {
        if deletes, job.deleteProtected, job.warnProtected, protectedChosen > 0 { askingForName = false; askingAboutProtected = true } else { await copy(again: wantsAgain) }
    }

    /// The answer to the warning, for this import only.
    func answerProtected(delete: Bool) async {
        guard askingAboutProtected else { return }
        await copy(again: wantsAgain, keepProtected: !delete)
    }
    func cancelProtected() { askingAboutProtected = false }

    /// - Parameter again: also copies what is already there.
    /// - Parameter keepProtected: protected originals stay this time, whatever the template says.
    func copy(again: Bool = false, keepProtected: Bool = false) async {
        // "Today" may be another day by now.
        choose()
        guard phase == .ready, let contents = wanted, let all = self.contents else { return }
        importedMarks = wantedMarks; keptProtected = 0
        askingForName = false; phase = .copying; message = nil; lastError = nil; result = nil; deletion = nil; comparison = nil; progress = WorkProgress(); paused = false; clock = WorkClock(); emptyFolders = []; labels = [:]; homes = []; backupHomes = []; missedBackups = job.backups.filter { leftOut.contains($0.id) }; title = nil; listing = FolderListing()
        let token = CancelToken(); cancel = token
        let job = active, planner = planner(), report = reporter(), use = CardUse()
        self.use = use
        let ledger = model.known, before = found, samples = samples, id = volume.id, folder = needsName || !hasProject ? nil : projectTitle
        let remove = deletes
        removes = remove
        let protected = job.deleteProtected && !keepProtected
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying a card")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        // Nothing is deleted without a comparison. Only copies in the cloud can be left out of it.
        let verify = job.verifyCopies || remove

        let book = await model.fingerprints()
        let trust = remove && job.deleteInCloud ? CloudTrust(contents.files, book: book, ledger: ledger) : nil
        let outcome = await Task.detached { () -> Result<(CopyResult, [PlannedGroup], [String]), Error> in
            Result {
                let known = again ? Known() : try Self.known(contents, all, job, id, ledger, before, samples, book, token)
                let plan = try planner.plan(contents)
                try CopyEngine().checkSpace(plan, known: known.first, backups: known.backups)
                // These come first, because the card may be taken out while the backups are still made.
                let extras = planner.extras(contents, for: plan)
                try CopyEngine().checkSpace(extras)
                let empty = planner.emptyFolders(plan)
                try CopyEngine().create(empty)
                // A backup that cannot be written to is reported with its files and does not stop the others.
                for b in job.backups { try? CopyEngine().create(planner.emptyFolders(plan, in: b)) }
                let planned = plan.flatMap(\.files)
                let first = planned.first { $0.file.category != .sidecar }?.home
                let names = empty.map { f in planned.compactMap(\.home).first { f.path.hasPrefix($0.path + "/") }.map { f.path.dropFirst($0.path.count + 1).replacingOccurrences(of: "/", with: " › ") } ?? f.lastPathComponent }
                let labels = Dictionary(planned.map { ($0.folder.path, $0.typeFolder ?? $0.kind.kindTitle) }, uniquingKeysWith: { a, b in a == b ? a : a + ", " + b })
                let homes = Set(planned.compactMap(\.home)).sorted { $0.path < $1.path }
                let backups = job.backups.map { b in (place: b, folders: Set(planned.map { $0.home(in: b) }).sorted { $0.path < $1.path }) }
                Task { @MainActor [weak self] in self?.backupHomes = backups; self?.emptyFolders = names; self?.labels = labels; self?.homes = homes; self?.title = first?.lastPathComponent }
                let more = extras.isEmpty ? nil : CopyEngine().run(extras, verify: verify, cancel: token) { _ in }
                var result = CopyEngine().run(plan, known: known.first, backups: known.backups, order: job.backupOrder, verifyKnown: remove, trust: trust, verify: verify, card: use, cancel: token, progress: report)
                if let more, let place = job.backups.first(where: { $0.layout == .card })?.path { result.add(extras: more, place: place) }
                return (result, plan, names)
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
            await model.remember(copied.fingerprints)
            if copied.isComplete { model.startOver(project: folder == nil ? nil : title ?? folder, text: project, template: chosen ? job.id : nil) }
            // Deleting needs a run without any problem.
            if remove, copied.isComplete {
                phase = .deleting
                keptProtected = protected ? 0 : plan.filter(\.group.isProtected).flatMap(\.files).count
                await delete(CardCleaner.removable(after: copied, plan: plan, protected: protected), protected: protected)
            }
            model.log(HistoryEntry(kind: .copy, card: volume.name, profile: job.name, project: projectTitle, copied: copied.copied,
                                   alreadyThere: copied.alreadyThere, deleted: deletion?.deleted ?? 0, bytes: copied.copiedBytes,
                                   folders: copied.folders.sorted(), failures: copied.problems + (deletion?.kept ?? []), cancelled: copied.cancelled, seconds: clock.elapsed))
            let ejecting = job.ejectAfterCopy && copied.isComplete
            if !mounted { phase = .ready } else if !ejecting { await scan(first: false) } else { phase = .ready; await eject() }
            model.notify(title: volume.name, text: copied.isComplete
                ? (verify ? L("Copied and verified: \(files(copied.copied)).", "Kopiert und geprüft: \(files(copied.copied)).") : L("Copied: \(files(copied.copied)).", "Kopiert: \(files(copied.copied))."))
                : L("Copying did not finish completely.", "Nicht alles konnte kopiert werden."))
            announce(copied.isComplete ? L("Import finished", "Import fertig") : L("Import not complete", "Import unvollständig"))
        }
    }

    private func delete(_ pairs: [VerifiedPair], protected: Bool) async {
        let root = volume.url
        let done = await Task.detached { CardCleaner.delete(pairs, cardRoot: root, protected: protected) }.value, kept = Set(done.kept.map(\.path))
        deletion = done; deletedUnread = pairs.filter { $0.isUnread && !kept.contains($0.source.relativePath) }.count
    }

    /// - Parameter backups: every file then has to be in each of them as well.
    func compare(with folders: [String], backups: [URL] = []) async {
        guard phase == .ready, let contents else { return }
        comparedFolders = folders + backups.map(\.path); phase = .comparing; message = nil; comparison = nil; result = nil; deletion = nil; title = nil; progress = WorkProgress()
        let token = CancelToken(); cancel = token
        let report = reporter(), urls = folders.map { URL(fileURLWithPath: $0) }
        let book = await model.fingerprints(), ledger = model.known
        let outcome = await Task.detached { Result { try CardCleaner.compare(contents, with: urls, backups: backups, book: book, ledger: ledger, cancel: token, progress: report) } }.value
        switch outcome {
        case .success(let r):
            comparison = r
            // The checksums are known now, so the next time the copies do not have to be on this Mac.
            await model.remember(r.groups.flatMap(\.found).map(\.fingerprint))
        case .failure(let error): if !(error is CancellationError) { message = explain(error) }
        }
        phase = .ready
    }

    /// - Parameter cloud: also deletes originals whose copy is only in the cloud.
    /// - Parameter protected: also deletes originals that were protected in the camera.
    func deleteCompared(cloud: Bool, protected: Bool) async {
        guard phase == .ready, let pairs = comparison?.removable(cloud: cloud, protected: protected), !pairs.isEmpty else { return }
        phase = .deleting
        await delete(pairs, protected: protected)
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
        let marks = result == nil ? wantedMarks : importedMarks
        return contents.files.filter { $0.category != .sidecar && !marks.contains(mark($0)) }.count + contents.unknownFiles.filter { !marks.contains($0) }.count
    }

    /// What to do with the card after an import.
    func cardNote(_ r: CopyResult) -> String {
        if mounted { return everythingVerified ? L("The card is still connected. You can format it in the camera.", "Die Karte ist noch verbunden. Du kannst sie in der Kamera formatieren.") : L("The card is still connected.", "Die Karte ist noch verbunden.") }
        if !r.isComplete { return L("The card is no longer connected. Insert it again, and Rawkive copies only the rest.", "Die Karte ist nicht mehr verbunden. Steck sie wieder ein, dann kopiert Rawkive nur den Rest.") }
        return everythingVerified ? L("You can remove the card now and format it in the camera.", "Du kannst die Karte jetzt entnehmen und in der Kamera formatieren.") : L("You can remove the card now.", "Du kannst die Karte jetzt entnehmen.")
    }

    func resultTitle(_ r: CopyResult) -> String {
        if r.isComplete { return leftBehind > 0 ? L("Selection imported.", "Auswahl importiert.") : L("All in your project.", "Alles im Projekt.") }
        return r.cancelled ? L("Import stopped.", "Import abgebrochen.") : r.onlyBackupsFailed ? L("Backup incomplete.", "Backup unvollständig.") : L("Not everything was copied.", "Nicht alles kopiert.")
    }

    /// The name of the card, with more detail if another one has the same name.
    var label: String {
        guard model.sessions.contains(where: { $0 !== self && $0.volume.name == volume.name }) else { return volume.name }
        let first = contents?.groups.map(\.date).min().map { $0.formatted(date: .numeric, time: .shortened) }
        return [volume.name, contents?.model, first].compactMap { $0 }.joined(separator: " · ")
    }

    /// True only if every single file on the card has a copy compared in this run.
    var everythingVerified: Bool {
        guard let result, result.isComplete, missedBackups.isEmpty, let contents else { return false }
        let safe = Set(result.verified.map(\.source.relativePath))
        return deletion == nil && contents.unknownFiles.allSatisfy(safe.contains) && contents.unreadable.isEmpty && !contents.files.isEmpty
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
    /// Every backup, and where it is or how much of it is missing.
    func backupStates(_ r: CopyResult) -> [(id: UUID, name: String, state: String)] {
        backupHomes.map { b in
            let n = r.backupFailures(b.place.path)
            let state = n > 0 ? L("missing for \(files(n))", n == 1 ? "fehlt bei 1 Datei" : "fehlt bei \(n) Dateien")
                : r.cancelled || r.mainFailures > 0 ? L("not complete", "unvollständig") : b.folders.map { shortPath($0.path) }.joined(separator: ", ")
            return (b.place.id, L("Backup ", "Backup ") + driveName(b.place.path), state)
        } + missedBackups.map { ($0.id, L("Backup ", "Backup ") + driveName($0.path), L("missing, not connected", "fehlt, nicht angeschlossen")) }
    }

    /// The place that is filled now. Nil if there is only one or all are filled at once.
    var roundTitle: String? {
        guard let p = progress.place else { return nil }
        let name = p == 0 ? L("main place", "Hauptort") : "Backup " + (backupHomes.indices.contains(p - 1) ? driveName(backupHomes[p - 1].place.path) : "\(p)")
        return L("\(p + 1) of \(progress.rounds): \(name)", "\(p + 1) von \(progress.rounds): \(name)")
    }

    /// What is already safe while the backups are still running.
    var safeNote: String? {
        guard phase == .copying, let p = progress.place, p > 0 else { return nil }
        let first = L("The main place is finished.", "Der Hauptort ist fertig.")
        if removes { return first + " " + L("The card has to stay until all backups are checked.", "Die Karte muss stecken bleiben, bis alle Backups geprüft sind.") }
        if !mounted { return first + " " + L("The backups are made without the card.", "Die Backups entstehen jetzt ohne die Karte.") }
        return progress.cardFree ? first + " " + L("You can take the card out now.", "Du kannst die Karte jetzt herausnehmen.") : first
    }

    /// Which source failed on the way. The rest came from another one.
    func sourceNote(_ r: CopyResult) -> String? {
        guard !r.lostOrigins.isEmpty, !r.backupOrigins.isDisjoint(with: Set([Origin.card] + (0...backupHomes.count).map(Origin.place)).subtracting(r.lostOrigins)) else { return nil }
        return r.lostOrigins.contains(.card) ? L("The card could no longer be read. The rest of the backups was made from a checked copy.", "Die Karte war nicht mehr lesbar. Der Rest der Backups kam von einer geprüften Kopie.")
            : L("The copy in the main place could no longer be read. The rest of the backups was made from the card.", "Die Kopie am Hauptort war nicht mehr lesbar. Der Rest der Backups kam von der Karte.")
    }
}

/// How a place is called in short: by its drive, or by its folder on this Mac.
func driveName(_ path: String) -> String {
    let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
    return parts.count > 2 && parts[1] == "Volumes" ? parts[2] : parts.last ?? path
}

/// The name of the choice, the same everywhere.
var cloudChoice: String { L("Also if the copy is only in the cloud", "Auch wenn die Kopie nur in der Cloud liegt") }
/// What Rawkive goes by if it cannot read the copy.
var cloudRule: String {
    L("Rawkive cannot check such copies without a download. It compares the card with the checksum from the import. Without one, name, size and time have to match.",
      "Solche Kopien kann Rawkive ohne Herunterladen nicht prüfen. Es vergleicht die Karte mit der Prüfsumme vom Import. Gibt es keine, müssen Name, Größe und Zeit stimmen.")
}

/// Nobody should have to guess why originals stay.
/// - Parameter allowed: the user accepts copies in the cloud, but these could not be assigned for sure.
func cloudKeeps(_ n: Int, allowed: Bool = false) -> String {
    let start = L("\(files(n)) \(n == 1 ? "is" : "are") only in the cloud. \(n == 1 ? "The original stays" : "The originals stay") on the card, because ", n == 1 ? "1 Datei liegt nur in der Cloud. Ihr Original bleibt auf der Karte, weil " : "\(n) Dateien liegen nur in der Cloud. Ihre Originale bleiben auf der Karte, weil ")
    if allowed { return start + L("the copies do not clearly match.", "die Kopien nicht eindeutig dazu passen.") }
    return start + L("Rawkive cannot check the copies without a download. You can download them or allow deleting all the same.", "Rawkive die Kopien ohne Herunterladen nicht prüfen kann. Du kannst sie herunterladen oder das Löschen trotzdem erlauben.")
}

func cloudGoes(_ n: Int) -> String {
    L("\(files(n)) \(n == 1 ? "is" : "are") only in the cloud. \(n == 1 ? "The original goes" : "The originals go") all the same.", n == 1 ? "1 Datei liegt nur in der Cloud. Ihr Original wird trotzdem gelöscht." : "\(n) Dateien liegen nur in der Cloud. Ihre Originale werden trotzdem gelöscht.")
}

extension CopyResult {
    var onlyBackupsFailed: Bool { !cancelled && unreadable.isEmpty && !failures.isEmpty && mainFailures == 0 }
    /// Everything the user has to look at.
    var problems: [FileFailure] { failures + unreadable.map { FileFailure(path: $0, reason: L("could not be read", "nicht lesbar")) } }
}

extension String { var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() } }
