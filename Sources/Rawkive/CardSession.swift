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
    var job: Profile
    var project = ""
    var newFiles = 0
    var newBytes: Int64 = 0
    var progress = WorkProgress()
    var result: CopyResult?
    var deletion: CleanResult?
    var comparison: CompareResult?
    var message: String?
    @ObservationIgnored private var cancel = CancelToken()

    var isBusy: Bool { [.copying, .deleting, .comparing].contains(phase) }
    /// Everything was copied earlier and nothing is to be deleted.
    var nothingToDo: Bool { newFiles == 0 && contents?.files.isEmpty == false && job.skipKnown && !(job.deleteAfterCopy && !volume.readOnly) }
    var isChanged: Bool { model.profiles.first { $0.id == job.id } != job }

    init(volume: Volume, model: AppModel) {
        self.volume = volume; self.model = model; job = model.defaultProfile
    }

    func scan(first: Bool) async {
        phase = .scanning
        let url = volume.url, custom = model.settings.customExtensions, known = model.known
        let token = CancelToken()
        cancel = token
        let outcome = await Task.detached { () -> Result<(CardContents, Int, Int64), Error> in
            Result {
                let c = try CardScanner.scan(url, custom: custom, cancel: token)
                let fresh = c.files.filter { known[$0.ledgerKey].map { !FileManager.default.fileExists(atPath: $0) } ?? true }
                return (c, fresh.count, fresh.reduce(0) { $0 + $1.size })
            }
        }.value
        switch outcome {
        case .success(let (c, count, size)):
            contents = c; newFiles = count; newBytes = size
            if first, model.settings.detectProfile, let match = model.profiles.first(where: { $0.autoDevices.contains(c.device) }) { job = match }
            phase = .ready
        case .failure(let error): phase = .failed(error.localizedDescription)
        }
    }

    func use(_ profile: Profile) { job = profile }

    // MARK: Destination

    private func planner() -> PathPlanner {
        PathPlanner(profile: job, project: project, device: contents?.device ?? .unknown, cardID: volume.id,
                    fallbackDeviceName: contents?.model ?? (contents?.device ?? .unknown).title)
    }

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

    var projects: [String] {
        guard !job.basePath.isEmpty, job.levels.first == .project else { return [] }
        let base = URL(fileURLWithPath: job.basePath)
        let found = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return found.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(\.lastPathComponent).sorted()
    }

    func explain(_ error: Error) -> String {
        switch error {
        case PlanError.noDestination(let c): L("No folder chosen for \(c.title).", "Für \(c.title) ist kein Zielordner gewählt.")
        case PlanError.destinationOnCard: L("The destination is on the card itself.", "Das Ziel liegt auf der Karte selbst.")
        case let e as NotEnoughSpace: L("Not enough space: \(bytes(e.needed)) needed, \(bytes(e.available)) free.", "Zu wenig Speicherplatz: \(bytes(e.needed)) nötig, \(bytes(e.available)) frei.")
        default: error.localizedDescription
        }
    }

    // MARK: Actions

    func stop() { cancel.cancel() }

    private func reporter() -> (WorkProgress) -> Void {
        let limiter = Limiter()
        return { [weak self] p in
            guard limiter.ready() || p.doneFiles == p.totalFiles else { return }
            Task { @MainActor in self?.progress = p }
        }
    }

    func copy() async {
        guard phase == .ready, let contents else { return }
        phase = .copying; message = nil; result = nil; deletion = nil; comparison = nil; progress = WorkProgress()
        let token = CancelToken(); cancel = token
        let job = job, planner = planner(), report = reporter()
        let known = job.skipKnown ? model.known : [:]
        let remove = job.deleteAfterCopy && !volume.readOnly
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying a card")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let outcome = await Task.detached { () -> Result<(CopyResult, [PlannedGroup]), Error> in
            Result {
                let plan = try planner.plan(contents)
                try CopyEngine().checkSpace(plan, known: known)
                return (CopyEngine().run(plan, known: known, verifyKnown: remove, cancel: token, progress: report), plan)
            }
        }.value

        switch outcome {
        case .failure(let error):
            message = explain(error)
            phase = .ready
        case .success(let (copied, plan)):
            result = copied
            model.remember(copied.verified)
            // Deleting needs a run without any problem.
            if remove, copied.isComplete {
                phase = .deleting
                await delete(CardCleaner.removable(after: copied, plan: plan))
            }
            model.log(HistoryEntry(kind: .copy, card: volume.name, profile: job.name, project: project, copied: copied.copied,
                                   alreadyThere: copied.alreadyThere, deleted: deletion?.deleted ?? 0, bytes: copied.copiedBytes,
                                   folders: copied.folders.sorted(), failures: copied.failures + (deletion?.kept ?? []), cancelled: copied.cancelled))
            let ejecting = job.ejectAfterCopy && copied.isComplete
            if !ejecting { await scan(first: false) } else { phase = .ready; await eject() }
            model.notify(title: volume.name, text: copied.isComplete
                ? L("\(copied.copied) files copied and verified.", "\(copied.copied) Dateien kopiert und geprüft.")
                : L("Copying did not finish completely.", "Nicht alles konnte kopiert werden."))
        }
    }

    private func delete(_ pairs: [VerifiedPair]) async {
        let root = volume.url
        deletion = await Task.detached { CardCleaner.delete(pairs, cardRoot: root) }.value
    }

    func compare(with folders: [String]) async {
        guard phase == .ready, let contents else { return }
        phase = .comparing; message = nil; comparison = nil; result = nil; deletion = nil; progress = WorkProgress()
        let token = CancelToken(); cancel = token
        let report = reporter(), urls = folders.map { URL(fileURLWithPath: $0) }
        let outcome = await Task.detached { Result { try CardCleaner.compare(contents, with: urls, cancel: token, progress: report) } }.value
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
