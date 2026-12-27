import Foundation
import Testing
@testable import RawkiveCore

@Suite struct Backups {
    /// A card, a main place and any number of backups.
    final class Setup {
        let s: Sandbox
        var p: Profile
        init(_ count: Int, order: BackupOrder = .mainFirst, layouts: [BackupPlace.Layout] = []) throws {
            s = try Sandbox(); p = s.profile(); p.backupOrder = order
            p.backups = (0..<count).map { BackupPlace(path: s.base.appendingPathComponent("b\($0 + 1)").path, layout: layouts.indices.contains($0) ? layouts[$0] : .project) }
        }
        func files(_ root: URL) -> [String] { ((FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String]) ?? []).filter { !URL(fileURLWithPath: $0).pathExtension.isEmpty }.sorted() }
        func files(_ n: Int) -> [String] { files(p.backups[n].url) }
        func plan(_ card: String = "SONY") throws -> [PlannedGroup] {
            var planner = PathPlanner(profile: p, project: "Projekt", device: .camera, cardID: "C", fallbackDeviceName: "Kamera")
            planner.cardName = card
            return try planner.plan(CardScanner.scan(s.card))
        }
        func run(_ plan: [PlannedGroup]? = nil, remove: Bool = false, verify: Bool = true, use: CardUse = CardUse(), watch: @escaping (WorkProgress) -> Void = { _ in }) throws -> CopyResult {
            let c = try CardScanner.scan(s.card), plan = try plan ?? self.plan()
            let found = try Dictionary(uniqueKeysWithValues: KnownCopies.roots(c, p, cardID: "C").map { ($0.path, try KnownCopies.search($0, for: c.files, card: s.card, cancel: CancelToken())) })
            func known(_ b: BackupPlace?) throws -> [String: String] { try KnownCopies.skipped(c, p, cardID: "C", in: b, ledger: [:], found: found) }
            return CopyEngine().run(plan, known: try known(nil), backups: try p.backups.map(known), order: p.backupOrder, verifyKnown: remove, verify: verify, card: use, cancel: CancelToken(), progress: watch)
        }
        /// Runs `action` once, as soon as round `n` starts.
        func at(_ n: Int, _ action: @escaping () -> Void) -> (WorkProgress) -> Void {
            var done = false
            return { if $0.round == n, !done { done = true; action() } }
        }
    }

    @Test(arguments: [0, 1, 5], BackupOrder.allCases) func everyPlaceGetsEverything(_ count: Int, _ order: BackupOrder) throws {
        let t = try Setup(count, order: order)
        for f in ["a.jpg", "a.arw", "b.mp4"] { try t.s.put("DCIM/" + f, String(repeating: f, count: 1_500_000)) }
        var last = WorkProgress(), rounds = Set<Int?>()
        let plan = try t.plan(), r = try t.run(plan) { last = $0; rounds.insert($0.place) }
        #expect(r.isComplete && r.copied == 3 && r.alreadyThere == 0 && r.verified.count == 3)
        #expect(r.verified.allSatisfy { $0.backupCopies.count == count } && r.fingerprints.count == 3)
        for n in 0..<count { #expect(t.files(n) == t.files(t.s.target) && t.files(n).count == 3) }
        #expect(last.doneBytes == last.totalBytes && last.fraction == 1 && last.roundFraction == 1 && last.doneFiles == 3)
        #expect(order == .together || count == 0 ? rounds == [nil] : rounds == Set((0...count).map { $0 }))
        #expect(CardCleaner.removable(after: r, plan: plan).count == 3)
        let again = try t.run()
        #expect(again.copied == 0 && again.alreadyThere == 3)
    }

    @Test func theMainPlaceIsCompleteBeforeTheFirstBackupStarts() throws {
        let t = try Setup(2); for n in 1...5 { try t.s.put("DCIM/\(n).jpg") }
        var main = -1, backup = -1, free = false
        _ = try t.run(watch: t.at(1) { main = t.files(t.s.target).count; backup = t.files(0).count })
        #expect(main == 5 && backup == 0)
        try FileManager.default.removeItem(at: t.s.target); try FileManager.default.removeItem(at: t.p.backups[0].url); try FileManager.default.removeItem(at: t.p.backups[1].url)
        try FileManager.default.createDirectory(at: t.s.target, withIntermediateDirectories: true)
        _ = try t.run { if $0.round == 1 { free = $0.cardFree } else if $0.round == 0 { #expect(!$0.cardFree) } }
        #expect(free, "The rest can be read from the main place")
    }

    /// The card is pulled out as soon as the main place is finished.
    @Test(arguments: [true, false]) func theCardMayGoAfterTheMainPlace(_ verify: Bool) throws {
        let t = try Setup(2); for n in 1...4 { try t.s.put("DCIM/\(n).jpg") }
        let away = t.s.base.appendingPathComponent("away")
        let r = try t.run(verify: verify, watch: t.at(1) { try! FileManager.default.moveItem(at: t.s.card, to: away) })
        #expect(r.isComplete && r.copied == 4, "\(r.failures)")
        #expect(t.files(0).count == 4 && t.files(1).count == 4 && !r.backupOrigins.isEmpty && !r.backupOrigins.contains(.card))
    }

    @Test func aReleasedCardIsNotReadAnyMore() throws {
        let t = try Setup(1); for n in 1...4 { try t.s.put("DCIM/\(n).jpg") }
        let use = CardUse()
        let r = try t.run(use: use, watch: t.at(1) { use.release() })
        #expect(r.isComplete && use.isFree && r.backupOrigins == [.place(0)] && t.files(0).count == 4)
    }

    /// The card is a real drive. It has to be free at once, or macOS refuses to eject it.
    @Test func aReleasedCardCanBeEjected() throws {
        let card = try SmallDrive(megabytes: 12), t = try Setup(1), use = CardUse()
        for n in 1...3 { try t.s.put("DCIM/\(n).jpg", in: card.url) }
        let plan = try PathPlanner(profile: t.p, project: "P", device: .camera, cardID: "C", fallbackDeviceName: "K").plan(CardScanner.scan(card.url))
        var free = false, ejected = false, asked = false
        let r = CopyEngine().run(plan, card: use, cancel: CancelToken()) { p in
            if p.round == 1, !asked { asked = true; free = p.cardFree; use.release(); ejected = use.isFree && card.eject() }
        }
        #expect(free && ejected && r.isComplete && t.files(0).count == 3 && !FileManager.default.fileExists(atPath: card.url.appendingPathComponent("DCIM").path))
    }

    /// Both places fail one after the other. What has a checked copy is still backed up.
    @Test func theCardFailsInTheMiddleOfTheMainPlace() throws {
        let t = try Setup(1); for n in 1...6 { try t.s.put("DCIM/\(n).jpg") }
        let away = t.s.base.appendingPathComponent("away")
        var moved = false
        let r = try t.run { p in if p.round == 0, p.doneFiles == 3, !moved { moved = true; try! FileManager.default.moveItem(at: t.s.card, to: away) } }
        #expect(!r.isComplete && r.copied == 3 && r.mainFailures == 3 && r.backupFailures() == 0 && r.lostOrigins == [.card])
        #expect(r.failures.allSatisfy { $0.reason.hasPrefix(FileFailure.reading) })
        #expect(t.files(0) == t.files(t.s.target) && t.files(0).count == 3)
        try FileManager.default.moveItem(at: away, to: t.s.card)
        let rest = try t.run()
        #expect(rest.isComplete && rest.copied == 3 && rest.alreadyThere == 3 && t.files(0).count == 6)
    }

    @Test func theMainPlaceFailsAndTheCardGoesOn() throws {
        let t = try Setup(2); for n in 1...4 { try t.s.put("DCIM/\(n).jpg") }
        let away = t.s.base.appendingPathComponent("away"), plan = try t.plan()
        let r = try t.run(plan, remove: true, watch: t.at(1) { try! FileManager.default.moveItem(at: t.s.target, to: away) })
        #expect(t.files(0).count == 4 && t.files(1).count == 4 && r.backupOrigins.contains(.card))
        let d = CardCleaner.delete(CardCleaner.removable(after: r, plan: plan), cardRoot: t.s.card, requireOtherVolume: false)
        #expect(d.deleted == 0 && t.files(t.s.card).count == 4, "The main copy is gone, so no original goes")
    }

    /// The copy in the main place was changed after it was checked. The backup must not take that over.
    @Test func aBackupNeverRepeatsADamagedMainCopy() throws {
        let t = try Setup(1); try t.s.put("DCIM/a.jpg", "right")
        let use = CardUse(), away = t.s.base.appendingPathComponent("away")
        func damage() { try! Data("wrong".utf8).write(to: t.s.target.appendingPathComponent("Projekt/Fotos/a.jpg")) }
        let good = try t.run(watch: t.at(1) { damage() })
        #expect(good.isComplete && (try! String(contentsOf: t.p.backups[0].url.appendingPathComponent("Projekt/Fotos/a.jpg"), encoding: .utf8)) == "right")
        // Now without the card as a way out.
        try FileManager.default.removeItem(at: t.p.backups[0].url); try FileManager.default.removeItem(at: t.s.target.appendingPathComponent("Projekt"))
        let bad = try t.run(use: use, watch: t.at(1) { damage(); try! FileManager.default.moveItem(at: t.s.card, to: away) })
        #expect(!bad.isComplete && bad.backupFailures() == 1 && bad.mainFailures == 0 && t.files(0).isEmpty && bad.verified.isEmpty)
        #expect(bad.failures.first?.place == t.p.backups[0].path)
    }

    /// One of five places cannot be written to.
    @Test(arguments: BackupOrder.allCases) func oneBadPlaceKeepsTheOriginals(_ order: BackupOrder) throws {
        let t = try Setup(5, order: order); try t.s.put("DCIM/a.jpg"); try t.s.put("DCIM/b.jpg")
        let bad = t.p.backups[2].url
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        chmod(bad.path, 0o500); defer { chmod(bad.path, 0o700) }
        let plan = try t.plan(), r = try t.run(plan, remove: true)
        #expect(!r.isComplete && r.copied == 2 && r.mainFailures == 0 && r.backupFailures() == 2 && r.backupFailures(bad.path) == 2 && r.backupFailures(t.p.backups[0].path) == 0)
        #expect(!r.failures.contains { $0.reason.contains(FileFailure.reading) }, "The drive is the problem, not the card")
        #expect(CardCleaner.removable(after: r, plan: plan).isEmpty)
        for n in [0, 1, 3, 4] { #expect(t.files(n).count == 2) }
        chmod(bad.path, 0o700)
        let rest = try t.run(remove: true)
        #expect(rest.isComplete && t.files(2).count == 2 && rest.verified.count == 2)
    }

    @Test func aFullDriveIsNoticedBeforeAnythingIsCopied() throws {
        let image = try SmallDrive(megabytes: 12)
        let t = try Setup(1); try t.s.put("DCIM/a.mp4", String(repeating: "x", count: 20_000_000))
        t.p.backups = [BackupPlace(path: image.url.appendingPathComponent("B").path)]
        let plan = try t.plan()
        #expect(throws: NotEnoughSpace.self) { try CopyEngine().checkSpace(plan) }
        // Something else filled it in the meantime.
        let r = try t.run(plan)
        #expect(r.copied == 1 && r.mainFailures == 0 && r.failures.map(\.reason) == [FileFailure.backup + "No space left on device"] && r.verified.isEmpty)
        #expect(t.files(0).isEmpty, "No half file stays behind")
    }

    @Test func aMissingPlaceIsNamed() throws {
        let t = try Setup(2); try t.s.put("DCIM/a.jpg")
        t.p.backups[1].path = "/Volumes/Fehlt/x"
        #expect(throws: PlanError.backupNotConnected("Fehlt")) { try t.plan() }
        t.p.backups[1].path = t.p.backups[0].path + "/innen"
        #expect(throws: PlanError.backupOverlaps) { try t.plan() }
    }

    @Test(arguments: BackupOrder.allCases) func aBackupCanLookLikeTheCard(_ order: BackupOrder) throws {
        let t = try Setup(2, order: order, layouts: [.card, .project]); t.p.renameEnabled = true; t.p.renamePattern = "{project}_{number}"
        try t.s.put("DCIM/100MSDCF/DSC1.JPG"); try t.s.put("DCIM/100MSDCF/DSC1.ARW"); try t.s.put("DCIM/101MSDCF/DSC1.JPG"); try t.s.put("PRIVATE/M4ROOT/CLIP/C1.MP4")
        // This name is taken in the main place. The card keeps its own names anyway.
        try t.s.put("Projekt/Videos/Projekt_0003.MP4", "other", in: t.s.target); try t.s.put("Projekt/Videos/Projekt_0004.MP4", "other", in: t.s.target)
        let r = try t.run()
        #expect(r.isComplete && t.files(0) == t.files(t.s.card).map { "Projekt/SONY/" + $0 }, "\(t.files(0))")
        #expect(t.files(1).count == 4 && t.files(1).allSatisfy { $0.contains("Projekt_") })
        #expect(try t.run().alreadyThere == 4)
        // The next card of the same name starts with the same numbers.
        try t.s.put("DCIM/100MSDCF/DSC1.JPG", "another card"); try t.s.put("DCIM/100MSDCF/DSC1.ARW", "another raw file")
        #expect(try t.run().isComplete)
        #expect(t.files(0).filter { $0.hasPrefix("Projekt/SONY 2/DCIM/100MSDCF/DSC1.") }.count == 2 && !t.files(0).contains { $0.contains("_2") })
    }

    @Test func aBackupFollowsTheNamesInTheMainPlace() throws {
        let t = try Setup(1); try t.s.put("DCIM/a.jpg", "new"); try t.s.put("DCIM/a.arw", "raw")
        try t.s.put("Projekt/Fotos/a.jpg", "old", in: t.s.target)
        _ = try t.run()
        #expect(t.files(0) == ["Projekt/Fotos/a_2.jpg", "Projekt/RAW/a_2.arw"])
    }

    /// The main place can be read faster than the slow card, or the other way round.
    @Test func placesOnOneDriveAreNotReadAndWrittenAtOnce() throws {
        let t = try Setup(1); try t.s.put("DCIM/a.jpg")
        #expect(try t.run().backupOrigins == [.card], "The main place is on the same drive as the backup")
        let image = try SmallDrive(megabytes: 40), u = try Setup(1); try u.s.put("DCIM/a.mp4", String(repeating: "x", count: 9_000_000))
        u.p.backups = [BackupPlace(path: image.url.appendingPathComponent("B").path)]
        #expect(try u.run().isComplete && u.files(0).count == 1)
    }

    @Test func oldTemplatesKeepTheirSecondCopy() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Alt","basePath":"/A","secondPath":"/B"}"#
        let one = try JSONDecoder().decode(Profile.self, from: Data(old.utf8)), two = try JSONDecoder().decode(Profile.self, from: Data(old.utf8))
        #expect(one.backups.map(\.path) == ["/B"] && one.backups[0].layout == .project && one.backupOrder == .mainFirst)
        #expect(one == two, "Reading a file twice is not a change")
        #expect(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(one)) == one)
        let none = try JSONDecoder().decode(Profile.self, from: Data(old.replacingOccurrences(of: "/B", with: "").utf8))
        #expect(none.backups.isEmpty)
    }

    @Test func aSharedFileCannotChangeBackupsUnnoticed() {
        func config(_ b: [String]) -> SharedConfig {
            var p = Profile(name: "A"); p.id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!; p.backups = b.map { BackupPlace(path: $0) }
            return SharedConfig(settings: AppSettings(), profiles: [p], home: "/h")
        }
        #expect(SharedConfig.risks(from: config(["/1", "/2"]), to: config(["/1"])) == [.noBackup(template: "A", path: "/2")])
        #expect(SharedConfig.risks(from: config(["/1"]), to: config(["/1", "/2"])) == [.backup(template: "A", path: "/2")])
        #expect(SharedConfig.risks(from: config(["/1", "/2"]), to: config(["/2", "/1"])).isEmpty)
    }
}

/// A real drive of its own, for tests about space and speed.
final class SmallDrive {
    let url: URL, image: URL
    init(megabytes: Int) throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("rawkive-drive-\(UUID().uuidString)")
        url = base.appendingPathComponent("mount"); image = base.appendingPathComponent("drive.dmg")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Self.hdiutil(["create", "-size", "\(megabytes)m", "-fs", "HFS+", "-volname", "Test", image.path])
        try Self.hdiutil(["attach", image.path, "-mountpoint", url.path, "-nobrowse"])
    }
    deinit {
        try? Self.hdiutil(["detach", url.path, "-force"])
        try? FileManager.default.removeItem(at: image.deletingLastPathComponent())
    }
    /// Without force, like the Finder.
    func eject() -> Bool { (try? Self.hdiutil(["detach", url.path])) != nil }
    private static func hdiutil(_ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = arguments; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
    }
}

@Suite struct Remembered {
    private func date(_ u: URL, _ t: Double = 1_700_000_000) throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: t)], ofItemAtPath: u.path) }
    private func skipped(_ s: Sandbox) throws -> [String] {
        let c = try CardScanner.scan(s.card), found = [s.target.path: try KnownCopies.search(s.target, for: c.files, card: s.card, cancel: CancelToken())]
        return try KnownCopies.skipped(c, s.profile(), cardID: "C", ledger: [:], found: found).keys.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted()
    }

    @Test func aRenamedFileIsRecognizedByItsContents() throws {
        let s = try Sandbox()
        // A burst: same second and same size.
        for n in 1...3 { try date(s.put("DCIM/DSC\(n).ARW", String(repeating: "\(n)", count: 90_000))) }
        try date(s.put("Hochzeit/Braut.ARW", String(repeating: "2", count: 90_000), in: s.target))
        try date(s.put("Hochzeit/Fremd.ARW", String(repeating: "9", count: 90_000), in: s.target))
        #expect(try skipped(s) == ["DSC2.ARW"])
        try date(s.target.appendingPathComponent("Hochzeit/Braut.ARW"), 1_700_000_500)
        #expect(try skipped(s) == [], "Another time is another recording")
    }

    @Test func checksumsSurviveOnDisk() throws {
        let s = try Sandbox(); try s.put("DCIM/a.jpg"); try s.put("DCIM/b.jpg")
        let r = try s.run(s.profile()).0, file = FingerprintFile(folder: s.base)
        #expect(r.fingerprints.count == 2 && file.load().isEmpty)
        try file.add([r.fingerprints[0]]); try file.add([r.fingerprints[1]])
        #expect(file.load() == r.fingerprints)
        // A crash cut off the last line.
        var data = try Data(contentsOf: file.url); data.removeLast(20); try data.write(to: file.url)
        try file.add([r.fingerprints[1]])
        #expect(file.load() == r.fingerprints)
        #expect(FingerprintBook(r.fingerprints).unknown(r.fingerprints).isEmpty && FingerprintBook().unknown(r.fingerprints).count == 2)
    }

    @Test func aCardIsRecognizedWithoutItsCopies() throws {
        let s = try Sandbox(); for n in ["a", "b", "c"] { try s.put("DCIM/\(n).jpg", "content \(n)") }
        let book = FingerprintBook(try s.run(s.profile()).0.fingerprints)
        try FileManager.default.removeItem(at: s.target.appendingPathComponent("Projekt/Fotos/a.jpg"))
        // Same name and size, but another picture.
        try s.put("DCIM/c.jpg", "content X")
        try s.put("DCIM/d.jpg", "content d")
        let r = try CardCleaner.compare(CardScanner.scan(s.card), with: [s.target], book: book, cancel: CancelToken()) { _ in }
        func status(_ n: String) -> CompareStatus? { r.groups.first { $0.group.lead?.name == n }?.status }
        #expect(status("a.jpg") == .remembered && status("b.jpg") == .present && status("c.jpg") == .missing && status("d.jpg") == .missing)
        #expect(r.removable.map(\.source.name) == ["b.jpg"], "A checksum alone never deletes anything")
    }

    @Test func uncheckedCopiesAreNotRemembered() throws {
        let s = try Sandbox(); try s.put("DCIM/a.jpg")
        let r = CopyEngine().run(try s.plan(s.profile()), verify: false, cancel: CancelToken()) { _ in }
        #expect(r.copied == 1 && r.fingerprints.isEmpty)
    }
}

/// Originals whose copy is only in the cloud.
@Suite struct CloudCopies {
    /// A card that was imported, and whose copies were then moved to the cloud.
    private final class Setup {
        let s: Sandbox
        var p: Profile, first = CopyResult()
        private var pretended: [URL] = []
        init(_ names: [String] = ["a.jpg", "b.jpg"], backup: Bool = false) throws {
            s = try Sandbox(); p = s.profile()
            if backup { p.backups = [BackupPlace(path: s.base.appendingPathComponent("b1").path)] }
            for n in names { try date(s.put("DCIM/\(n)", "content \(n)")) }
            first = try run(trust: false).result
        }
        deinit { pretended.forEach(PretendedClouds.shared.remove) }
        func date(_ u: URL) throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: u.path) }
        func copy(_ n: String) -> URL { s.target.appendingPathComponent("Projekt/Fotos/\(n)") }
        func free(_ n: String) { let u = copy(n); PretendedClouds.shared.add(u); pretended.append(u) }
        func load(_ n: String) { PretendedClouds.shared.remove(copy(n)) }
        var book: FingerprintBook { FingerprintBook(first.fingerprints) }
        func run(trust: Bool, book: FingerprintBook = FingerprintBook(), ledger: [String: [String]] = [:]) throws -> (result: CopyResult, pairs: [VerifiedPair]) {
            let c = try CardScanner.scan(s.card), plan = try s.plan(p)
            let found = try Dictionary(uniqueKeysWithValues: KnownCopies.roots(c, p, cardID: "C").map { ($0.path, try KnownCopies.search($0, for: c.files, card: s.card, book: book, cancel: CancelToken())) })
            func known(_ b: BackupPlace?) throws -> [String: String] { try KnownCopies.skipped(c, p, cardID: "C", in: b, ledger: ledger, found: found) }
            let r = CopyEngine().run(plan, known: try known(nil), backups: try p.backups.map(known), verifyKnown: true, trust: trust ? CloudTrust(c.files, book: book, ledger: ledger) : nil, cancel: CancelToken()) { _ in }
            return (r, CardCleaner.removable(after: r, plan: plan))
        }
        func delete(_ pairs: [VerifiedPair]) -> CleanResult { CardCleaner.delete(pairs, cardRoot: s.card, requireOtherVolume: false) }
        var left: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: s.card.appendingPathComponent("DCIM").path)) ?? []).sorted() }
    }

    @Test func originalsStayUnlessTheUserWantsOtherwise() throws {
        let t = try Setup(); t.free("a.jpg")
        let no = try t.run(trust: false, book: t.book)
        #expect(no.result.cloudOnly == 1 && no.result.accepted.isEmpty && no.pairs.map(\.source.name) == ["b.jpg"])
        let yes = try t.run(trust: true, book: t.book)
        #expect(yes.result.cloudOnly == 0 && yes.result.copied == 0 && yes.pairs.count == 2)
        #expect(yes.result.accepted.map(\.source.name) == ["a.jpg"] && yes.result.verified.map(\.source.name) == ["b.jpg"], "An unread copy never counts as verified")
        #expect(yes.result.fingerprints.count == 1, "Nothing new was learned about the copy")
        let d = t.delete(yes.pairs)
        #expect(d.deleted == 2 && d.kept.isEmpty && t.left.isEmpty)
    }

    @Test func theChecksumOfTheImportDecides() throws {
        let t = try Setup(); t.free("a.jpg"); t.free("b.jpg")
        // Same name, size and time, but another picture.
        try t.date(t.s.put("DCIM/a.jpg", "CONTENT a.jpg"))
        let r = try t.run(trust: true, book: t.book)
        #expect(r.pairs.map(\.source.name) == ["b.jpg"] && r.result.cloudOnly == 1)
        // Renamed by hand, but still the same file.
        let new = t.copy("Braut.jpg")
        t.load("b.jpg"); try FileManager.default.moveItem(at: t.copy("b.jpg"), to: new); t.free("Braut.jpg")
        #expect(try t.run(trust: true, book: t.book).pairs.map(\.source.name) == ["b.jpg"])
    }

    @Test func withoutAChecksumTheNameHasToMatch() throws {
        let t = try Setup(["a.jpg"]); t.free("a.jpg")
        #expect(try t.run(trust: true).pairs.count == 1)
        t.load("a.jpg"); try FileManager.default.moveItem(at: t.copy("a.jpg"), to: t.copy("x.jpg")); t.free("x.jpg")
        let guess = try t.run(trust: true)
        #expect(guess.pairs.isEmpty && guess.result.cloudOnly == 1, "Alike from outside is not enough")
        let key = try #require(CardScanner.scan(t.s.card).files.first).ledgerKey
        #expect(try t.run(trust: true, ledger: [key: [t.copy("x.jpg").path]]).pairs.count == 1, "Rawkive gave it that name")
        // A second file that looks the same: nobody knows which of them the copy is.
        try t.date(t.s.put("DCIM/101/a.jpg", "CONTENT a.jpg"))
        #expect(try t.run(trust: true, ledger: [key: [t.copy("x.jpg").path]]).pairs.allSatisfy { !$0.isUnread })
    }

    @Test func everyPlaceStillCounts() throws {
        let t = try Setup(backup: true); t.free("a.jpg"); t.free("b.jpg")
        let backup = t.p.backups[0].url.appendingPathComponent("Projekt/Fotos/a.jpg")
        #expect(try t.run(trust: true, book: t.book).pairs.count == 2)
        // The backup is on this Mac, so it is compared, and what is broken is made again.
        try "BROKEN! a.jpg".prefix(13).write(to: backup, atomically: false, encoding: .utf8); try t.date(backup)
        let r = try t.run(trust: true, book: t.book)
        #expect(r.result.isComplete && r.result.copied == 1 && r.pairs.count == 2)
        #expect(r.pairs.allSatisfy { p in p.backupCopies.allSatisfy { (try? Data(contentsOf: $0)) == (try? Data(contentsOf: p.source.url)) } })
    }

    @Test func whatChangesBeforeDeletingIsKept() throws {
        let t = try Setup(["a.jpg", "b.jpg", "c.jpg"]); for n in ["a.jpg", "b.jpg", "c.jpg"] { t.free(n) }
        let pairs = try t.run(trust: true, book: t.book).pairs
        #expect(pairs.count == 3)
        // Downloaded meanwhile: now it can be compared, and one of them is broken.
        t.load("a.jpg"); t.load("b.jpg")
        let h = try FileHandle(forWritingTo: t.copy("b.jpg")); try h.write(contentsOf: Data("X".utf8)); try h.close(); try t.date(t.copy("b.jpg"))
        try FileManager.default.removeItem(at: t.copy("c.jpg"))
        let d = t.delete(pairs)
        #expect(d.deleted == 1 && d.kept.count == 2 && t.left == ["b.jpg", "c.jpg"])
    }

    @Test func comparingOffersTheSameChoice() throws {
        let t = try Setup(); t.free("a.jpg")
        let r = try CardCleaner.compare(CardScanner.scan(t.s.card), with: [t.s.target], book: t.book, cancel: CancelToken()) { _ in }
        #expect(r.cloudOnly == 1 && r.removable.map(\.source.name) == ["b.jpg"] && r.removable(cloud: false).count == 1)
        #expect(r.removable(cloud: true).map(\.source.name).sorted() == ["a.jpg", "b.jpg"] && r.groups.flatMap(\.found).allSatisfy { !$0.isUnread })
        #expect(t.delete(r.removable(cloud: true)).deleted == 2 && t.left.isEmpty)
    }

    @Test func theChoiceIsOffAndCannotArriveUnnoticed() throws {
        var a = Profile(name: "A"), b = a
        #expect(!a.deleteInCloud)
        b.deleteInCloud = true
        #expect(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(b)).deleteInCloud)
        a.deleteAfterCopy = true; b.deleteAfterCopy = true
        func config(_ p: Profile) throws -> SharedConfig { SharedConfig(settings: AppSettings(), profiles: [p]) }
        #expect(try SharedConfig.risks(from: config(a), to: config(b)) == [.deletesInCloud(template: "A")] && SharedConfig.risks(from: config(b), to: config(a)).isEmpty)
    }
}
