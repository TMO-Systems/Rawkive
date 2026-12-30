import CryptoKit
import Foundation
import Testing
@testable import RawkiveCore

/// A temporary card and target folder.
final class Sandbox {
    let base: URL, card: URL, target: URL
    init() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("rawkive-test-\(UUID().uuidString)")
        card = base.appendingPathComponent("card"); target = base.appendingPathComponent("target")
        for u in [card, target] { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
    }
    deinit { try? FileManager.default.removeItem(at: base) }

    @discardableResult
    func put(_ path: String, _ text: String? = nil, in root: URL? = nil) throws -> URL {
        let url = (root ?? card).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((text ?? "content of \(path)").utf8).write(to: url)
        return url
    }
    func profile() -> Profile {
        var p = Profile(name: "Test", folders: .tree([.project, .type], folders: [
            TypeFolder(name: "Fotos", categories: [.photo]), TypeFolder(name: "RAW", categories: [.raw]),
            TypeFolder(name: "Videos", categories: [.video]), TypeFolder(name: "360", categories: [.spherical]),
        ]))
        p.basePath = target.path
        return p
    }
    func plan(_ p: Profile, project: String = "Projekt") throws -> [PlannedGroup] {
        try PathPlanner(profile: p, project: project, device: .camera, cardID: "C", fallbackDeviceName: "Kamera").plan(CardScanner.scan(card))
    }
    func run(_ p: Profile, known: [String: String] = [:], verifyKnown: Bool = false) throws -> (CopyResult, [PlannedGroup]) {
        let plan = try plan(p)
        return (CopyEngine().run(plan, known: known, verifyKnown: verifyKnown, cancel: CancelToken()) { _ in }, plan)
    }
    func has(_ path: String, in root: URL? = nil) -> Bool { FileManager.default.fileExists(atPath: (root ?? target).appendingPathComponent(path).path) }
    func text(_ path: String) -> String? { try? String(contentsOf: target.appendingPathComponent(path), encoding: .utf8) }
    func allTargetFiles() -> [String] {
        (FileManager.default.enumerator(atPath: target.path)?.allObjects as? [String] ?? []).filter { !$0.hasSuffix("/") && URL(fileURLWithPath: $0).pathExtension != "" }
    }
}

@Suite struct Scanning {
    @Test func sonyClipThumbnailAndMetadataBelongTogether() throws {
        let s = try Sandbox()
        try s.put("PRIVATE/M4ROOT/CLIP/C0001.MP4")
        try s.put("PRIVATE/M4ROOT/CLIP/C0001M01.XML", #"<Device manufacturer="Sony" modelName="ILCE-7M4"/>"#)
        try s.put("PRIVATE/M4ROOT/THMBNL/C0001T01.JPG")
        try s.put("PRIVATE/M4ROOT/SUB/C0001S03.MP4")
        let c = try CardScanner.scan(s.card)
        try #require(c.groups.count == 1)
        #expect(c.groups[0].primaries.map(\.name) == ["C0001.MP4"])
        #expect(c.model == "ILCE-7M4")
        #expect(c.device == .camera)
    }

    @Test func insta360LensesAndPreviewBelongTogether() throws {
        let s = try Sandbox()
        try s.put("DCIM/Camera01/VID_20240131_101530_00_001.insv")
        try s.put("DCIM/Camera01/VID_20240131_101530_10_001.insv")
        try s.put("DCIM/Camera01/LRV_20240131_101530_01_001.lrv")
        try s.put("DCIM/Camera01/LRV_20240131_101530_11_001.insv")
        let c = try CardScanner.scan(s.card)
        try #require(c.groups.count == 1)
        #expect(c.groups[0].primaries.count == 2)
        #expect(c.device == .spherical)
        #expect(PathPlanner.format(c.groups[0].date, "yyyy-MM-dd HHmmss") == "2024-01-31 101530")
    }

    @Test func goProPreviewBelongsToVideo() throws {
        let s = try Sandbox()
        for f in ["GX010123.MP4", "GL010123.LRV", "GX010123.THM"] { try s.put("DCIM/100GOPRO/\(f)") }
        try s.put("MISC/version.txt", #"{"camera type":"HERO11 Black",}"#)
        let c = try CardScanner.scan(s.card)
        try #require(c.groups.count == 1)
        #expect(c.device == .actionCam)
        #expect(c.model == "GoPro HERO11 Black")
    }

    @Test func djiDrone() throws {
        let s = try Sandbox()
        for e in ["MP4", "SRT", "LRF"] { try s.put("DCIM/DJI_001/DJI_20240131101530_0001_D.\(e)") }
        let c = try CardScanner.scan(s.card)
        try #require(c.groups.count == 1)
        #expect(c.device == .drone)
    }

    @Test func sameNameInOtherFolderIsAnotherRecording() throws {
        let s = try Sandbox()
        try s.put("DCIM/100CANON/IMG_0001.CR3"); try s.put("DCIM/100CANON/IMG_0001.JPG"); try s.put("DCIM/101CANON/IMG_0001.JPG")
        #expect(try CardScanner.scan(s.card).groups.count == 2)
    }

    @Test func unknownFilesAreReportedAndSystemFilesIgnored() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg"); try s.put("DCIM/._a.jpg"); try s.put("notes.pages"); try s.put(".Trashes/501/b.jpg")
        let c = try CardScanner.scan(s.card)
        #expect(c.files.map(\.name) == ["a.jpg"])
        #expect(c.unknownFiles == ["notes.pages"])
        #expect(try CardScanner.scan(s.card, custom: ["pages": .photo]).files.count == 2)
    }
}

@Suite struct Planning {
    @Test func sortsByTypeAndKeepsSidecarsWithVideo() throws {
        let s = try Sandbox()
        try s.put("DCIM/DJI_0001.MP4"); try s.put("DCIM/DJI_0001.SRT"); try s.put("DCIM/IMG_2.JPG"); try s.put("DCIM/IMG_2.CR3")
        _ = try s.run(s.profile())
        #expect(Set(s.allTargetFiles()) == ["Projekt/Videos/DJI_0001.MP4", "Projekt/Videos/DJI_0001.SRT", "Projekt/Fotos/IMG_2.JPG", "Projekt/RAW/IMG_2.CR3"])
    }

    @Test func destinationModes() throws {
        var p = Profile(name: "x")
        p.basePath = "/base"
        p.mode = .rules
        p.rules = [DestinationRule(category: .video, device: .drone, path: "/drone"), DestinationRule(category: .spherical, path: "/360")]
        #expect(p.root(for: .video, device: .drone, cardID: "")?.path == "/drone")
        #expect(p.root(for: .video, device: .camera, cardID: "")?.path == "/base")
        #expect(p.root(for: .spherical, device: .camera, cardID: "")?.path == "/360")
        p.mode = .perCard; p.cardPaths = ["A": "/a"]
        #expect(p.root(for: .photo, device: .camera, cardID: "A")?.path == "/a")
        #expect(p.root(for: .photo, device: .camera, cardID: "B")?.path == "/base")
        p.mode = .perCategory; p.categoryPaths = ["photo": "/p"]
        #expect(p.root(for: .photo, device: .camera, cardID: "")?.path == "/p")
    }

    @Test func renamingKeepsGroupsTogetherAndSparesSpherical() throws {
        let s = try Sandbox()
        try s.put("DCIM/DJI_20240131101530_0001_D.MP4"); try s.put("DCIM/DJI_20240131101530_0001_D.SRT")
        try s.put("DCIM/VID_20240131_101530_00_001.insv")
        var p = s.profile(); p.renameEnabled = true; p.renamePattern = "{date}_{project}"
        _ = try s.run(p)
        #expect(Set(s.allTargetFiles()) == ["Projekt/Videos/2024-01-31_Projekt.MP4", "Projekt/Videos/2024-01-31_Projekt.SRT", "Projekt/360/VID_20240131_101530_00_001.insv"])
    }

    @Test func projectNameCannotEscapeTheTarget() {
        #expect(PathPlanner.clean("../../etc") == "-..-etc")
        #expect(PathPlanner.clean("..") == nil)
        #expect(PathPlanner.clean("Hochzeit: Meyer/Müller") == "Hochzeit- Meyer-Müller")
    }

    @Test func refusesTheCardAsTargetAndMissingTargets() throws {
        let s = try Sandbox(); try s.put("DCIM/a.jpg")
        var p = s.profile(); p.basePath = s.card.appendingPathComponent("backup").path
        #expect(throws: PlanError.destinationOnCard) { try s.plan(p) }
        p.basePath = ""
        #expect(throws: PlanError.noDestination(.photo)) { try s.plan(p) }
    }

    @Test func oldProfilesStayReadable() throws {
        let p = try JSONDecoder().decode(Profile.self, from: Data(#"{"name":"Alt"}"#.utf8))
        #expect(p.name == "Alt" && p.deleteAfterCopy == false && p.folders.map(\.name) == ["{project}"])
    }
}

@Suite struct Copying {
    @Test func neverOverwritesAndSkipsIdentical() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "new"); try s.put("DCIM/b.jpg", "same")
        try s.put("Projekt/Fotos/a.jpg", "old", in: s.target); try s.put("Projekt/Fotos/b.jpg", "same", in: s.target)
        let (r, _) = try s.run(s.profile())
        #expect(r.copied == 1 && r.alreadyThere == 1 && r.isComplete)
        #expect(s.text("Projekt/Fotos/a.jpg") == "old")
        #expect(s.text("Projekt/Fotos/a_2.jpg") == "new")
    }

    @Test func sameNamesFromTwoCardFoldersBothSurvive() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/a.jpg", "one"); try s.put("DCIM/101/a.jpg", "two")
        let (r, _) = try s.run(s.profile())
        #expect(r.copied == 2)
        #expect(Set([s.text("Projekt/Fotos/a.jpg"), s.text("Projekt/Fotos/a_2.jpg")]) == ["one", "two"])
    }

    @Test func suffixAppliesToTheWholeGroup() throws {
        let s = try Sandbox()
        try s.put("DCIM/v.MP4", "new"); try s.put("DCIM/v.SRT", "newsrt")
        try s.put("Projekt/Videos/v.MP4", "old", in: s.target)
        _ = try s.run(s.profile())
        #expect(s.has("Projekt/Videos/v_2.MP4") && s.has("Projekt/Videos/v_2.SRT") && !s.has("Projekt/Videos/v.SRT"))
    }

    @Test func keepsDatesAndLeavesNoPartialFiles() throws {
        let s = try Sandbox()
        let u = try s.put("DCIM/a.jpg")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: u.path)
        _ = try s.run(s.profile())
        let copy = s.target.appendingPathComponent("Projekt/Fotos/a.jpg")
        #expect(try copy.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        #expect(try FileManager.default.contentsOfDirectory(atPath: copy.deletingLastPathComponent().path) == ["a.jpg"])
    }

    @Test func cancellingLeavesNothingHalfDone() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", String(repeating: "x", count: 20_000_000))
        let token = CancelToken()
        let r = CopyEngine().run(try s.plan(s.profile()), cancel: token) { if $0.doneBytes > 0 { token.cancel() } }
        #expect(r.cancelled && r.verified.isEmpty && s.allTargetFiles().isEmpty)
    }

    @Test func unreadableFileIsReportedAndOthersContinue() throws {
        let s = try Sandbox()
        let bad = try s.put("DCIM/a.jpg"); try s.put("DCIM/b.jpg")
        chmod(bad.path, 0)
        let (r, plan) = try s.run(s.profile())
        #expect(r.failures.map(\.path) == ["DCIM/a.jpg"] && r.copied == 1 && !r.isComplete)
        #expect(CardCleaner.removable(after: r, plan: plan).map(\.source.name) == ["b.jpg"])
    }

    @Test func knownFilesAreSkippedOnlyWhileTheCopyExists() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg")
        let old = try s.put("elsewhere/a.jpg", "content of DCIM/a.jpg", in: s.target)
        let key = try CardScanner.scan(s.card).files[0].id
        let (r, _) = try s.run(s.profile(), known: [key: old.path])
        #expect(r.copied == 0 && r.alreadyThere == 1 && r.verified.isEmpty)
        // Same size, other contents: must be copied when a deletion depends on it.
        try Data("CONTENT of DCIM/a.jpg".utf8).write(to: old)
        let (r2, _) = try s.run(s.profile(), known: [key: old.path], verifyKnown: true)
        #expect(r2.copied == 1)
    }
}

@Suite struct Cleaning {
    func compare(_ s: Sandbox) throws -> CompareResult {
        try CardCleaner.compare(CardScanner.scan(s.card), with: [s.target], cancel: CancelToken()) { _ in }
    }

    @Test func findsRenamedCopiesAndDeletesOnlyThose() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "AAAA"); try s.put("DCIM/b.jpg", "BBBB")
        try s.put("deep/other-name.jpg", "AAAA", in: s.target); try s.put("deep/b.jpg", "XXXX", in: s.target)
        let r = try compare(s)
        #expect(r.removable.map(\.source.name) == ["a.jpg"])
        let d = CardCleaner.delete(r.removable, cardRoot: s.card, requireOtherVolume: false)
        #expect(d.deleted == 1 && d.kept.isEmpty)
        #expect(!s.has("DCIM/a.jpg", in: s.card) && s.has("DCIM/b.jpg", in: s.card))
    }

    @Test func halfARecordingIsNeverRemoved() throws {
        let s = try Sandbox()
        try s.put("DCIM/VID_20240131_101530_00_001.insv", "lens one"); try s.put("DCIM/VID_20240131_101530_10_001.insv", "lens TWO")
        try s.put("x.insv", "lens one", in: s.target)
        let r = try compare(s)
        #expect(r.groups.map(\.status) == [.partial] && r.removable.isEmpty)
    }

    @Test func keepsFilesThatChangedAfterTheComparison() throws {
        let s = try Sandbox()
        let a = try s.put("DCIM/a.jpg", "AAAA"); try s.put("DCIM/b.jpg", "BBBB"); try s.put("DCIM/c.jpg", "CCCC")
        try s.put("a.jpg", "AAAA", in: s.target); let b = try s.put("b.jpg", "BBBB", in: s.target); let c = try s.put("c.jpg", "CCCC", in: s.target)
        let pairs = try compare(s).removable
        #expect(pairs.count == 3)
        try Data("ZZZZ".utf8).write(to: a); try Data("ZZZZ".utf8).write(to: b); try FileManager.default.removeItem(at: c)
        let d = CardCleaner.delete(pairs, cardRoot: s.card, requireOtherVolume: false)
        #expect(d.deleted == 0 && d.kept.count == 3)
    }

    @Test func refusesCopiesOnTheSameVolume() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "AAAA"); try s.put("a.jpg", "AAAA", in: s.target)
        #expect(CardCleaner.delete(try compare(s).removable, cardRoot: s.card).deleted == 0)
        #expect(s.has("DCIM/a.jpg", in: s.card))
    }

    @Test func theCardIsNotProofOfItself() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "AAAA"); try s.put("DCIM/copy.jpg", "AAAA")
        let r = try CardCleaner.compare(CardScanner.scan(s.card), with: [s.base], cancel: CancelToken()) { _ in }
        #expect(r.removable.isEmpty)
    }

    @Test func aLinkToTheCardIsNotProofEither() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "AAAA")
        let link = s.base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: s.card)
        let r = try CardCleaner.compare(CardScanner.scan(s.card), with: [link], cancel: CancelToken()) { _ in }
        #expect(r.removable.isEmpty)
        var p = s.profile(); p.basePath = link.path
        #expect(throws: PlanError.destinationOnCard) { try s.plan(p) }
    }

    @Test func emptyFilesAreNeverRemoved() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", ""); try s.put("a.jpg", "", in: s.target)
        #expect(try compare(s).removable.isEmpty)
    }

    @Test func excludedRecordingsBlockTheirGroup() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg"); try s.put("DCIM/a.cr3"); try s.put("DCIM/b.mp4"); try s.put("DCIM/b.thm")
        var p = s.profile(); p.categories.remove(.raw); p.excludedExtensions = ["thm"]
        let (r, plan) = try s.run(p)
        #expect(CardCleaner.removable(after: r, plan: plan).map(\.source.name) == ["b.mp4"])
    }
}

@Suite struct Templates {
    private func rename(_ p: inout Profile, _ name: String) { p.folders[0].name = name }

    @Test func projectFolderIsBuiltFromItsParts() throws {
        let s = try Sandbox()
        var p = s.profile()
        var planner = PathPlanner(profile: p, project: "Herbst/wald", device: .camera, cardID: "C", fallbackDeviceName: "ILCE-7M4")
        planner.today = Date(timeIntervalSince1970: 1_792_324_800)
        func name(_ template: String) -> String? { rename(&p, template); planner.profile = p; return planner.projectFolder(p.main) }
        #expect(name("{project}") == "Herbst-wald")
        #expect(name("{camera} {date} - {project} fertig") == "ILCE-7M4 2026-10-18 - Herbst-wald fertig")
        #expect(name("{project}-{date}") == "Herbst-wald-2026-10-18")
        planner.project = ""
        #expect(name("{project}-{date}") == "2026-10-18")
        #expect(name("{date}_{project}_{camera}") == "2026-10-18_ILCE-7M4")
        #expect(name("{date}_{project}") == "2026-10-18")
        #expect(name("{project}") == nil)
        planner.existingFolder = "Alt"
        #expect(name("{date}_{project}") == "Alt")
    }

    @Test func numberedFoldersContinue() throws {
        let s = try Sandbox()
        func dir(_ p: String) throws { try FileManager.default.createDirectory(at: s.target.appendingPathComponent(p), withIntermediateDirectories: true) }
        func next(_ template: String, _ project: String = "Neu") -> String? {
            let p = Profile(name: "T", folders: [FolderNode(name: template, takesRest: true)])
            var planner = PathPlanner(profile: p, project: project, device: .camera, cardID: "C", fallbackDeviceName: "K")
            planner.today = Date(timeIntervalSince1970: 1_792_324_800)
            return planner.name(p.folders[0], in: p.main, date: planner.today, camera: nil, inside: s.target)
        }
        #expect(next("{counter:001}_{project}") == "001_Neu" && next("{counter:5}_{project}") == "5_Neu" && next("{counter}-{project}") == "001-Neu")
        for d in ["01_Alt", "07_Meier", "2026-10-18_Datum", "99-x", "Ohne", "12345678_Lang"] { try dir(d) }
        #expect(next("{counter:01}_{project}") == "08_Neu")
        #expect(next("{counter:0001}_{project}") == "0008_Neu")
        #expect(next("{counter:1}_{project}") == "08_Neu", "The style on disk is kept")
        #expect(next("{counter:50}_{project}") == "50_Neu")
        #expect(next("{counter:01}-{project}") == "100-Neu", "2026-10-18 is a date, 99 is followed by 100")
        #expect(next("{counter:01}_{project}", "meier") == "07_Meier", "The same project continues in its folder")
        #expect(next("{counter:01}_{project}", "") == "08")
        try dir("08"); #expect(next("{counter:01}_{project}", "") == "09")
        try dir("Karte_1"); #expect(next("Karte_{counter:1}") == "Karte_2")
        #expect(next("{project} ({counter:1})", "A+B") == "A+B (1)")
        #expect(NameTemplate("{counter:x}{counter:1234567}{project:1}", known: FolderToken.names).tokens.isEmpty)
    }

    @Test func numbersStayTheSameWithinOneImport() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG"); try s.put("DCIM/100/A.ARW")
        var p = s.profile()
        p.folders = [FolderNode(name: "{counter:001}_{project}", takesRest: true, children: [
            FolderNode(name: "Karte_{counter:1}", children: [FolderNode(name: "RAW", categories: [.raw]), FolderNode(name: "JPG", categories: [.photo])]), FolderNode(name: "Leer")])]
        func run(_ project: String) throws -> [String] {
            let planner = PathPlanner(profile: p, project: project, device: .camera, cardID: "C", fallbackDeviceName: "K")
            let plan = try planner.plan(CardScanner.scan(s.card))
            try CopyEngine().create(planner.emptyFolders(plan))
            #expect(CopyEngine().run(plan, known: [:], cancel: CancelToken()) { _ in }.isComplete)
            return Set(plan.flatMap(\.files).map { String($0.folder.path.dropFirst(s.target.path.count + 1)) } + planner.emptyFolders(plan).map { String($0.path.dropFirst(s.target.path.count + 1)) }).sorted()
        }
        #expect(try run("A") == ["001_A/Karte_1/JPG", "001_A/Karte_1/RAW", "001_A/Leer"])
        #expect(try run("B") == ["002_B/Karte_1/JPG", "002_B/Karte_1/RAW", "002_B/Leer"])
        #expect(try run("A") == ["001_A/Karte_2/JPG", "001_A/Karte_2/RAW", "001_A/Leer"])
    }

    @Test func onlyTheFolderOfTheTemplateCounts() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG", "aaa"); try s.put("DCIM/100/B.JPG", "bbb")
        let contents = try CardScanner.scan(s.card)
        var here = s.profile(), there = s.profile()
        here.basePath = s.base.appendingPathComponent("hier").path; there.basePath = s.base.appendingPathComponent("dort").path
        let planner = PathPlanner(profile: here, project: "P", device: .camera, cardID: "C", fallbackDeviceName: "K")
        let ledger = CopyEngine().run(try planner.plan(contents), known: [:], cancel: CancelToken()) { _ in }.copies
        #expect(ledger.count == 2)
        func skipped(_ p: Profile, _ ledger: [String: [String]]) throws -> Int {
            let roots = KnownCopies.roots(contents, p, cardID: "C")
            let found = try Dictionary(uniqueKeysWithValues: roots.map { ($0.path, try KnownCopies.search($0, for: contents.files, card: s.card, cancel: CancelToken())) })
            return try KnownCopies.skipped(contents, p, cardID: "C", ledger: ledger, found: found).count
        }
        #expect(try skipped(here, ledger) == 2 && skipped(there, ledger) == 0)
        #expect(try skipped(here, [:]) == 2, "Found in the folder even without a history")
        there.skipAnywhere = true
        #expect(try skipped(there, ledger) == 2 && skipped(there, [:]) == 0)
        here.skipKnown = false
        #expect(try skipped(here, ledger) == 0)
        // A copy that was renamed is still known, one that was deleted is not.
        here.skipKnown = true
        let a = try #require(ledger.first { $0.key.hasPrefix("a.jpg") }), new = here.basePath + "/umbenannt.jpg"
        try FileManager.default.moveItem(atPath: a.value[0], toPath: new)
        #expect(try skipped(here, ledger) == 2 && skipped(here, [:]) == 2)
        try FileManager.default.removeItem(atPath: new)
        #expect(try skipped(here, ledger) == 1)
    }

    @Test func settingsOfThisMacHaveDefaults() throws {
        #expect(try JSONDecoder().decode(MacSettings.self, from: Data("{}".utf8)).menuBarIcon)
        let old = try JSONDecoder().decode(MacSettings.self, from: Data(#"{"menuBarIcon":false}"#.utf8))
        #expect(!old.menuBarIcon && !old.dockIcon && !old.startHidden, "Nothing changes for people who update")
        var m = MacSettings(); m.menuBarIcon = false; m.dockIcon = true; m.startHidden = true
        #expect(try JSONDecoder().decode(MacSettings.self, from: JSONEncoder().encode(m)) == m)
    }

    @Test func namesAreEditedPieceByPiece() {
        func t(_ s: String) -> NameTemplate { NameTemplate(s, known: FolderToken.names) }
        for s in ["", "RAW", "{project}", "a{project}_{date}b", "{x}{project}{", "}{{day}"] { #expect(t(s).string == s) }
        func insert(_ s: String, _ token: String, _ slot: Int) -> String { var n = t(s); n.insert(token, at: slot); return n.string }
        #expect(insert("", "project", 0) == "{project}")
        #expect(insert("{project}", "date", 1) == "{project}_{date}")
        #expect(insert("{project}", "date", 0) == "{date}_{project}")
        #expect(insert("{project} - {date}", "camera", 1) == "{project} - {camera} - {date}")
        #expect(insert("Shooting", "date", 0) == "Shooting_{date}")
        func remove(_ s: String, _ i: Int) -> String { var n = t(s); n.remove(at: i); return n.string }
        #expect(remove("{project}-{date}", 0) == "{date}" && remove("{project}-{date}", 1) == "{project}")
        #expect(remove("{project}-{day}_{date}", 1) == "{project}-{date}" && remove("RAW {day}", 0) == "RAW ")
        var n = t("{project} - {date}"); n.move(at: 1, by: -1)
        #expect(n.string == "{date} - {project}")
    }

    @Test func treeIsRearranged() throws {
        var t: [FolderNode] = .tree([.project, .type], folders: [
            TypeFolder(name: "RAW", categories: [.raw]), TypeFolder(name: "JPG", categories: [.photo]), TypeFolder(name: "Schnitt", categories: []),
        ])
        func shape(_ t: [FolderNode]) -> String { t.map { $0.name + ($0.takesRest ? "*" : "") + ($0.children.isEmpty ? "" : "(" + shape($0.children) + ")") }.joined(separator: " ") }
        func id(_ name: String) throws -> UUID { try #require(t.path { $0.name == name }?.last).id }
        #expect(shape(t) == "{project}*(RAW JPG Schnitt)")
        t.addLevel(FolderNode(name: "{year}"), in: try id("{project}"))
        #expect(shape(t) == "{project}({year}*(RAW JPG) Schnitt)")
        t.addLevel(FolderNode(name: "{day}"), in: try id("RAW"))
        let day = try id("{day}"), jpg = try id("JPG")
        #expect(shape(t) == "{project}({year}*(RAW({day}) JPG) Schnitt)" && t.find(day)?.categories == [.raw])
        let before = t
        t.move(try id("{project}"), .inside(try id("JPG"))); t.move(try id("JPG"), .after(try id("JPG")))
        #expect(t == before)
        t.move(try id("JPG"), .before(try id("Schnitt")))
        #expect(shape(t) == "{project}({year}*(RAW({day})) JPG Schnitt)")
        t.dissolve(try id("{year}"))
        #expect(shape(t) == "{project}(RAW({day}) JPG Schnitt)")
        t.assign(.raw, to: try id("JPG"))
        #expect(t.find(day)?.categories == [] && t.find(jpg)?.categories == [.raw, .photo])
        t.addLevel(FolderNode(name: "{camera}"), in: nil)
        #expect(shape(t) == "{camera}*({project}(RAW({day}) JPG Schnitt))")
    }

    @Test func filesFollowTheTree() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG"); try s.put("DCIM/100/A.ARW"); try s.put("DCIM/100/T.WAV")
        var p = s.profile()
        p.folders = [FolderNode(name: "{project} - {year}", takesRest: true, children: [
            FolderNode(name: "Tage", children: [FolderNode(name: "{day}", categories: [.raw])]), FolderNode(name: "Bilder", categories: [.photo]),
            FolderNode(name: "Leer", children: [FolderNode(name: "Tiefer")]),
        ])]
        let planner = PathPlanner(profile: p, project: "P", device: .camera, cardID: "C", fallbackDeviceName: "K")
        let plan = try planner.plan(CardScanner.scan(s.card))
        #expect(CopyEngine().run(plan, known: [:], cancel: CancelToken()) { _ in }.isComplete)
        let date = try #require(plan.first).group.date, home = "P - " + PathPlanner.format(date, "yyyy")
        for f in ["\(home)/Bilder/A.JPG", "\(home)/Tage/\(PathPlanner.format(date, "yyyy-MM-dd"))/A.ARW", "\(home)/T.WAV"] { #expect(s.has(f), "\(f)") }
        #expect(planner.emptyFolders(plan).map(\.path) == [s.target.appendingPathComponent("\(home)/Leer/Tiefer").path])
        #expect(Set(plan.flatMap(\.files).map { $0.typeFolder ?? "-" }) == ["Bilder", "Tage", "-"])
        #expect(Set(plan.flatMap(\.files).compactMap(\.home?.lastPathComponent)) == [home])
    }

    @Test func fileTypesCanHaveTheirOwnPlace() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG"); try s.put("DCIM/100/A.ARW"); try s.put("DCIM/100/V.MP4"); try s.put("DCIM/100/V.SRT")
        var p = s.profile()
        var photos = p.main
        photos.id = UUID(); photos.categories = [.photo, .raw]; photos.path = s.base.appendingPathComponent("Z").path
        photos.folders[0].name = "{project}_{camera}"; photos.folders[0].children.append(FolderNode(name: "Auswahl"))
        var videos = Place(categories: [.video])
        videos.path = s.base.appendingPathComponent("Y").path; videos.folders = .tree([.year, .project], folders: [])
        p.places = [photos, videos]
        p.folders[0].children.append(FolderNode(name: "Schnitt"))
        let planner = PathPlanner(profile: p, project: "P", device: .camera, cardID: "C", fallbackDeviceName: "K")
        let plan = try planner.plan(CardScanner.scan(s.card))
        #expect(CopyEngine().run(plan, known: [:], cancel: CancelToken()) { _ in }.isComplete)
        let year = PathPlanner.format(try #require(plan.first { $0.group.lead?.category == .video }).group.date, "yyyy")
        for f in ["Z/P_K/Fotos/A.JPG", "Z/P_K/RAW/A.ARW", "Y/\(year)/P/V.MP4", "Y/\(year)/P/V.SRT"] { #expect(s.has(f, in: s.base), "\(f)") }
        #expect(s.allTargetFiles().isEmpty)
        #expect(planner.emptyFolders(plan).map(\.path) == [s.base.appendingPathComponent("Z/P_K/Auswahl").path])
        #expect(Set(plan.flatMap(\.files).compactMap(\.home?.path)) == [s.base.appendingPathComponent("Z/P_K").path, s.base.appendingPathComponent("Y/\(year)/P").path])
        // Without a path of its own, a type stays in the main folder but keeps its structure.
        p.places[1].path = ""
        #expect(try s.plan(p, project: "P").flatMap(\.files).contains { $0.folder.path == s.target.appendingPathComponent("\(year)/P").path })
    }

    @Test func aMissingDriveIsReportedBeforeCopying() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/V.MP4")
        var p = s.profile()
        var videos = Place(categories: [.video]); videos.path = "/Volumes/Rawkive-gibt-es-nicht/Videos"
        p.places = [videos]
        #expect(throws: PlanError.notConnected("Rawkive-gibt-es-nicht")) { try s.plan(p) }
    }

    @Test func olderTemplatesAreCarriedOver() throws {
        func read(_ json: String) throws -> Profile { try JSONDecoder().decode(Profile.self, from: Data(json.utf8)) }
        func shape(_ t: [FolderNode]) -> String { t.map { $0.name + ($0.takesRest ? "*" : "") + ($0.children.isEmpty ? "" : "(" + shape($0.children) + ")") }.joined(separator: " ") }
        let types = #""typeFolders":[{"id":"6F0E3C1E-0000-4000-8000-000000000001","name":"RAW","categories":["raw"],"extensions":[]},{"id":"6F0E3C1E-0000-4000-8000-000000000002","name":"Schnitt","categories":[],"extensions":[]}]"#
        // Version 0.10 without an order, 0.11 with one, and the project below the types.
        let a = try read(#"{"name":"A","levels":["project","day","type"],"nameParts":["project","date"],"# + types + "}")
        #expect(shape(a.folders) == "{date}_{project}({day}*(RAW Schnitt))")
        let b = try read(#"{"name":"B","levels":["type","day"],"projectName":["project","camera"],"# + types + "}")
        #expect(shape(b.folders) == "RAW({day}) Schnitt {day}*")
        let c = try read(#"{"name":"C","levels":["year","type","project"],"projectName":["project","date"],"# + types + "}")
        #expect(shape(c.folders) == "{project}_{date}({year}*(RAW Schnitt))")
        let d = try read(#"{"name":"D"}"#)
        #expect(shape(d.folders) == "{project}*" && d.verifyCopies && !d.startImmediately)
        // Two Macs must get the same result from the same file.
        let raw = #"{"id":"6F0E3C1E-0000-4000-8000-000000000009","name":"E","mode":"perCategory","basePath":"/b","categoryPaths":{"video":"/v"},"# + types + "}"
        let e = try read(raw)
        #expect(try e == read(raw))
        #expect(e.mode == .single && e.places.count == 1)
        #expect(e.root(for: .video, device: .camera, cardID: "")?.path == "/v" && e.root(for: .photo, device: .camera, cardID: "")?.path == "/b")
        #expect(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(e)) == e)
    }

    @Test func emptyFoldersAreCreatedInTheProject() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG")
        var p = s.profile()
        p.folders[0].children.append(FolderNode(name: "04_Schnitt"))
        let planner = PathPlanner(profile: p, project: "P", device: .camera, cardID: "C", fallbackDeviceName: "K")
        let folders = planner.emptyFolders(try planner.plan(CardScanner.scan(s.card)))
        #expect(folders.map(\.path) == [s.target.appendingPathComponent("P/04_Schnitt").path])
        try CopyEngine().create(folders)
        #expect(s.has("P/04_Schnitt"))
    }

    @Test func progressIsCountedPerFolder() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG"); try s.put("DCIM/100/B.JPG"); try s.put("DCIM/100/C.MP4")
        let first = try s.run(s.profile()).0
        let known = Dictionary(uniqueKeysWithValues: first.verified.map { ($0.source.id, $0.copy.path) })
        #expect(known.count == 3)
        try s.put("DCIM/100/D.MP4")
        for old in [[:], known] as [[String: String]] {
            final class Box: @unchecked Sendable { var last = WorkProgress() }
            let box = Box()
            _ = CopyEngine().run(try s.plan(s.profile()), known: old, cancel: CancelToken()) { box.last = $0 }
            let photos = box.last.folders[s.target.appendingPathComponent("Projekt/Fotos").path]
            let videos = try #require(box.last.folders[s.target.appendingPathComponent("Projekt/Videos").path])
            #expect(photos?.files == (old.isEmpty ? 2 : nil))
            #expect(videos.files == (old.isEmpty ? 2 : 1))
            #expect(box.last.folders.values.allSatisfy { $0.doneFiles == $0.files && $0.doneBytes == $0.bytes })
            #expect(box.last.fraction == 1)
        }
    }

    @Test func copiesWithoutComparisonAreNeverDeleted() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG")
        let plan = try s.plan(s.profile())
        let r = CopyEngine().run(plan, verify: false, cancel: CancelToken()) { _ in }
        #expect(r.copied == 1 && r.isComplete)
        #expect(r.verified.isEmpty)
        #expect(r.copies.count == 1)
        #expect(CardCleaner.removable(after: r, plan: plan).isEmpty)
    }

    @Test func pausingHoldsTheWorkAndStoppingEndsIt() async throws {
        let s = try Sandbox()
        try s.put("DCIM/100/A.JPG")
        let plan = try s.plan(s.profile())
        let token = CancelToken()
        token.pause()
        let work = Task.detached { CopyEngine().run(plan, cancel: token) { _ in } }
        try await Task.sleep(for: .milliseconds(150))
        #expect(s.allTargetFiles().isEmpty)
        token.resume()
        #expect(await work.value.copied == 1)

        token.pause()
        let second = Task.detached { CopyEngine().run(plan, cancel: token) { _ in } }
        try await Task.sleep(for: .milliseconds(50))
        token.cancel()
        #expect(await second.value.cancelled)
    }
}

@Suite struct SharedConfigs {
    private func config(_ names: String...) -> SharedConfig {
        SharedConfig(settings: AppSettings(), profiles: names.map { var p = Profile(name: $0); p.basePath = "/h/a/Bilder"; return p }, home: "/h/a")
    }
    private func merge(_ base: SharedConfig, _ mine: SharedConfig, _ theirs: SharedConfig) -> SharedConfig {
        SharedConfig.merge(base: base, mine: mine, theirs: theirs) { $0 + " (Kopie)" }
    }

    @Test func pathsFitTheOtherMac() {
        var p = Profile(name: "A"); p.basePath = "/h/a/Bilder"
        var v = Place(categories: [.video]); v.path = "/Volumes/Y/Videos"; p.places = [v]
        var other = Place(categories: [.audio]); other.path = "/h/ab/Ton"; p.places.append(other)
        let c = SharedConfig(settings: AppSettings(), profiles: [p], home: "/h/a")
        #expect(c.profiles[0].basePath == "~/Bilder")
        let there = c.local(home: "/h/b").profiles[0]
        #expect(there.basePath == "/h/b/Bilder" && there.places.map(\.path) == ["/Volumes/Y/Videos", "/h/ab/Ton"])
    }

    @Test func changesOfBothMacsAreJoined() {
        let base = config("A", "B", "C")
        var mine = base, theirs = base
        mine.profiles[0].name = "A2"; mine.profiles.remove(at: 2); mine.settings.detectProfile = false
        theirs.profiles[1].name = "B2"; theirs.profiles.append(Profile(name: "D")); theirs.settings.insertAction = .window
        let r = merge(base, mine, theirs)
        #expect(r.profiles.map(\.name) == ["A2", "B2", "D"])
        #expect(!r.settings.detectProfile && r.settings.insertAction == .window)
        #expect(merge(base, base, theirs) == theirs && merge(base, mine, base) == mine)
    }

    @Test func aConflictLosesNothing() {
        let base = config("A", "B")
        var mine = base, theirs = base
        mine.profiles[0].name = "hier"; theirs.profiles[0].name = "dort"
        mine.profiles[1].name = "behalten"; theirs.profiles.remove(at: 1)
        #expect(merge(base, mine, theirs).profiles.map(\.name) == ["hier", "dort (Kopie)", "behalten"])
    }

    @Test func unreadableFilesAreNotOverwritten() throws {
        let s = try Sandbox()
        let file = s.target.appendingPathComponent("Mein Rawkive.json")
        #expect(try SharedConfig.read(file) == nil)
        let c = config("A")
        try c.write(to: file)
        #expect(try SharedConfig.read(file) == c)
        try s.put("Mein Rawkive.json", "{kaputt", in: s.target)
        #expect(throws: SharedConfig.FileError.unreadable) { try SharedConfig.read(file) }
        try s.put("Mein Rawkive.json", #"{"version":99}"#, in: s.target)
        #expect(throws: SharedConfig.FileError.newerVersion) { try SharedConfig.read(file) }
        #expect(throws: SharedConfig.FileError.folderMissing) { try SharedConfig.read(s.target.appendingPathComponent("weg/c.json")) }
    }
}

@Suite struct Trust {
    /// Share of a file that is still in memory.
    private func cached(_ url: URL) -> Double {
        let fd = open(url.path, O_RDONLY); defer { close(fd) }
        let size = Int(lseek(fd, 0, SEEK_END)), page = Int(getpagesize())
        let m = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0)!; defer { munmap(m, size) }
        var pages = [CChar](repeating: 0, count: (size + page - 1) / page)
        mincore(m, size, &pages)
        return Double(pages.filter { $0 & 1 != 0 }.count) / Double(pages.count)
    }

    @Test func copiesAreCheckedOnTheDriveAndNotInMemory() throws {
        let s = try Sandbox()
        let source = try s.put("DCIM/a.mp4", String(repeating: "0123456789abcdef", count: 2_000_000))
        let copy = s.target.appendingPathComponent("a.mp4")
        _ = try FileIO.copy(source, to: [copy], cancel: CancelToken()) { _ in }
        #expect(cached(copy) < 0.05)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
    }

    /// Reading, hashing and writing overlap. Every length around the size of one part has to survive that.
    @Test func filesOfAnyLengthArriveUnchanged() throws {
        let s = try Sandbox()
        for size in [0, 1, FileIO.chunk - 1, FileIO.chunk, FileIO.chunk + 1, 3 * FileIO.chunk + 5] {
            var data = Data(count: size)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
            let source = s.card.appendingPathComponent("\(size)"), copies = ["a", "b"].map { s.target.appendingPathComponent("\(size)\($0)") }
            try data.write(to: source)
            var done: Int64 = 0
            let r = try FileIO.copy(source, to: copies, cancel: CancelToken()) { done += $0 }
            #expect(r.hash == Data(SHA256.hash(data: data)) && r.errors.allSatisfy { $0 == nil } && done == Int64(size))
            for c in copies { #expect(try Data(contentsOf: c) == data && FileIO.hash(c, cancel: CancelToken()) == r.hash) }
        }
    }

    @Test func aDifferentFileOfTheSameSizeDoesNotHideTheCopy() throws {
        let s = try Sandbox()
        try s.put("DCIM/A.JPG", "right")
        try s.put("a/A.JPG", "wrong", in: s.target)
        try s.put("b/A.JPG", "right", in: s.target)
        try s.put("DCIM/B.JPG", "other")
        let r = try CardCleaner.compare(CardScanner.scan(s.card), with: [s.target], cancel: CancelToken()) { _ in }
        #expect(r.removable.map(\.source.name) == ["A.JPG"] && r.removable.first?.copy.path.hasSuffix("b/A.JPG") == true)
    }

    @Test func severalCardsCanBeReadAtTheSameTime() {
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            let n = String(format: "%06d", i)
            #expect(FileTypes.groupKey(relativePath: "DCIM/100GOPRO/GX\(n).MP4") == "/DCIM/100GOPRO/GOPRO_\(n)")
            #expect(CardScanner.dateFromName("DJI_20240131\(n.suffix(4))30_0001_D") != nil || Int(n.suffix(4))! % 100 > 59 || Int(n.suffix(4))! / 100 > 23)
        }
    }

    private func date(_ u: URL) throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: u.path) }
    private func skipped(_ s: Sandbox, ledger: [String: [String]] = [:]) throws -> [String] {
        let c = try CardScanner.scan(s.card)
        let found = [s.target.path: try KnownCopies.search(s.target, for: c.files, card: s.card, cancel: CancelToken())]
        return try KnownCopies.skipped(c, s.profile(), cardID: "C", ledger: ledger, found: found).keys.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted()
    }

    @Test func sameNameSizeAndTimeAreNotEnough() throws {
        let s = try Sandbox()
        // Two cameras of the same model that fired in the same second.
        let one = String(repeating: "A", count: 200_000), two = String(repeating: "A", count: 100_000) + String(repeating: "B", count: 100_000)
        try date(s.put("DCIM/DSC1.ARW", two)); try date(s.put("Alt/DSC1.ARW", one, in: s.target))
        #expect(try skipped(s) == [])
        try date(s.put("Neu/DSC1.ARW", two, in: s.target))
        #expect(try skipped(s) == ["DSC1.ARW"], "The right one is found among several")
    }

    @Test func twinsOnOneCardAreBothCopiedAndRecognized() throws {
        let s = try Sandbox()
        try date(s.put("DCIM/100/DSC1.JPG", "one")); try date(s.put("DCIM/101/DSC1.JPG", "two"))
        let (r, _) = try s.run(s.profile())
        #expect(r.copied == 2 && r.copies.values.map(\.count) == [2])
        #expect(try skipped(s, ledger: r.copies).count == 2)
        try FileManager.default.removeItem(at: s.target.appendingPathComponent("Projekt/Fotos/DSC1.JPG"))
        #expect(try skipped(s, ledger: r.copies).count == 1, "Only the twin whose copy is gone is new")
    }

    @Test func damagedFoldersMakeAnImportIncomplete() throws {
        let s = try Sandbox()
        try s.put("DCIM/100/a.jpg"); let bad = try s.put("DCIM/101/b.jpg").deletingLastPathComponent()
        chmod(bad.path, 0); defer { chmod(bad.path, 0o755) }
        let c = try CardScanner.scan(s.card)
        #expect(c.unreadable.count == 1)
        var r = CopyResult(); #expect(r.isComplete)
        r.unreadable = c.unreadable; #expect(!r.isComplete)
    }

    @Test func rescuedFilesAreOffered() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg"); try s.put("LOST.DIR/b.jpg"); try s.put("LOST.DIR/1234")
        let c = try CardScanner.scan(s.card)
        #expect(c.files.map(\.name).sorted() == ["a.jpg", "b.jpg"] && c.unknownFiles == ["LOST.DIR/1234"])
    }

    @Test func clipsOfTheSameNameInOneRecordingGetTheirOwnNames() throws {
        let s = try Sandbox()
        try s.put("PRIVATE/M4ROOT/CLIP/C0001.MP4", "clip"); try s.put("PRIVATE/M4ROOT/GENERAL/C0001.MP4", "general")
        let (r, _) = try s.run(s.profile())
        #expect(r.isComplete && r.copied == 2)
        #expect(Set([s.text("Projekt/Videos/C0001.MP4"), s.text("Projekt/Videos/C0001-2.MP4")]) == ["clip", "general"])
        let (again, _) = try s.run(s.profile())
        #expect(again.copied == 0 && again.alreadyThere == 2)
    }

    @Test func onlyOldLeftoversOfRawkiveAreRemoved() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg")
        let id = UUID().uuidString, old = ".rawkive-\(id).partial", fresh = ".rawkive-\(UUID().uuidString).partial"
        for n in [old, fresh, ".rawkive-notes.partial", "film.partial"] { try s.put("Projekt/Fotos/" + n, "x", in: s.target) }
        for n in [old, ".rawkive-notes.partial", "film.partial"] { try date(s.target.appendingPathComponent("Projekt/Fotos/" + n)) }
        _ = try s.run(s.profile())
        #expect(!s.has("Projekt/Fotos/" + old))
        #expect(s.has("Projekt/Fotos/" + fresh) && s.has("Projekt/Fotos/.rawkive-notes.partial") && s.has("Projekt/Fotos/film.partial"))
    }

    @Test func spaceIsCountedOnlyForNewFiles() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "12345"); try s.put("DCIM/b.jpg", "123")
        let plan = try s.plan(s.profile()), all = try CopyEngine().space(plan)
        #expect(all.count == 1 && all[0].needed == 8 && all[0].isEnough)
        let old = try s.put("alt/a.jpg", "12345", in: s.target), id = plan.flatMap(\.files).first { $0.file.name == "a.jpg" }!.file.id
        #expect(try CopyEngine().space(plan, known: [id: old.path]).first?.needed == 3)
    }
}

@Suite struct Everyday {
    @Test func recordersAndCinemaCardsAreRecognized() throws {
        for files in [["STEREO/FOLDER01/ZOOM0001.WAV", "MULTI/FOLDER01/ZOOM0002_Tr1.WAV"], ["A001_10031015_C001.braw"], ["A001.RDM/A001_C001.RDC/A001_C001_001.R3D"],
                      ["CONTENTS/CLIPS001/A001/A001.CRM", "CONTENTS/CLIPS001/A001/A001.XML"], ["PRIVATE/M4ROOT/CLIP/C1.MP4"]] {
            let s = try Sandbox(); for f in files { try s.put(f) }
            #expect(CardScanner.looksLikeCameraCard(s.card), "\(files)")
        }
        // Drives that only happen to hold recordings.
        for files in [["Projekt/Audio/a.wav", "Projekt/schnitt.prproj"], ["a.braw", "b.jpg"], ["Urlaub/film.mp4"], ["musik.mp3"], ["brief.pdf"], []] {
            let s = try Sandbox(); for f in files { try s.put(f) }
            #expect(!CardScanner.looksLikeCameraCard(s.card), "\(files)")
        }
        let s = try Sandbox(); try s.put("STEREO/ZOOM0001.WAV")
        #expect(try CardScanner.scan(s.card).device == .recorder)
        try s.put("DCIM/a.jpg")
        #expect(try CardScanner.scan(s.card).device == .camera)
    }

    @Test func everyPanoramaKeepsItsFolder() throws {
        let s = try Sandbox()
        func shot(_ path: String, _ time: Double) throws { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + time)], ofItemAtPath: s.put(path).path) }
        for i in 1...3 { try shot("DCIM/PANORAMA/100_0001/DJI_000\(i).JPG", Double(i)); try shot("DCIM/PANORAMA/100_0002/DJI_000\(i).JPG", 600 + Double(i)) }
        try shot("DCIM/DJI_001/DJI_0001.JPG", 0)
        let (r, _) = try s.run(s.profile())
        #expect(r.isComplete && r.copied == 7)
        let files = s.allTargetFiles()
        #expect(files.filter { $0.hasPrefix("Projekt/Fotos/Panorama_") }.count == 6 && !files.contains { $0.contains("_2.JPG") })
        #expect(Set(files.map { ($0 as NSString).deletingLastPathComponent }).count == 3)
        let (again, _) = try s.run(s.profile())
        #expect(again.copied == 0 && again.alreadyThere == 7)
    }

    @Test func previewsCanBeLeftOut() throws {
        let s = try Sandbox()
        try s.put("DCIM/DJI_1.MP4"); try s.put("DCIM/DJI_1.LRF"); try s.put("DCIM/DJI_1.SRT")
        try s.put("PRIVATE/M4ROOT/CLIP/C1.MP4"); try s.put("PRIVATE/M4ROOT/THMBNL/C1T01.JPG"); try s.put("PRIVATE/M4ROOT/CLIP/C1M01.XML")
        var p = s.profile(); p.skipPreviews = true; p.skipThumbnails = true
        let (r, plan) = try s.run(p)
        #expect(Set(s.allTargetFiles().map { ($0 as NSString).lastPathComponent }) == ["DJI_1.MP4", "DJI_1.SRT", "C1.MP4", "C1M01.XML"])
        #expect(CardCleaner.removable(after: r, plan: plan).count == 4)
    }

    @Test func sharedFilesCannotMakeRiskyChangesUnnoticed() {
        var a = Profile(name: "A"); a.basePath = "/h/a/Bilder"
        func config(_ p: [Profile], _ s: AppSettings = AppSettings()) -> SharedConfig { SharedConfig(settings: s, profiles: p, home: "/h/a") }
        var b = a; b.name = "B"; b.folders = [FolderNode(name: "x")]; b.ejectAfterCopy = false
        #expect(SharedConfig.risks(from: config([a]), to: config([b])).isEmpty, "Harmless changes need no question")
        b.deleteAfterCopy = true; b.startImmediately = true; b.verifyCopies = false; b.basePath = "/Volumes/X"
        var s = AppSettings(); s.insertAction = .copy
        #expect(SharedConfig.risks(from: config([a]), to: config([b], s)) == [.deletes(template: "B"), .unchecked(template: "B"), .destination(template: "B", path: "/Volumes/X"), .starts(template: "B"), .copiesRightAway])
        #expect(SharedConfig.risks(from: config([b], s), to: config([a])).count == 1, "Going back to safe only changes the place")
        b.id = UUID(); b.basePath = "/h/a/Bilder"; b.startImmediately = false; b.verifyCopies = true
        #expect(SharedConfig.risks(from: config([a]), to: config([a, b])) == [.deletes(template: "B")])
    }

    @Test func foldersOfTheSystemAreRefused() throws {
        func bad(_ p: String) -> Bool { PathPlanner.isProtected(URL(fileURLWithPath: p), home: "/Volumes/Home/x") }
        #expect(bad("/Volumes/Home/x/Library/LaunchAgents") && bad("/Volumes/Home/x/library/Fonts") && bad("/Volumes/Home/x/.ssh") && bad("/Library/LaunchDaemons") && bad("/Applications"))
        #expect(!bad("/Volumes/Home/x/Pictures/Rawkive") && !bad("/Volumes/SSD/Projekte") && !bad("/Volumes/Home/x/Library/CloudStorage/Dropbox/Fotos") && !bad("/Volumes/Home/x/Library/Mobile Documents/com~apple~CloudDocs/Fotos"))
        #expect(FileTypes.category(name: "evil.plist", parents: [], custom: ["plist": .photo]) == nil)
        #expect(FileTypes.category(name: "a.xyz", parents: [], custom: ["xyz": .photo]) == .photo)
        let s = try Sandbox(); try s.put("DCIM/a.jpg")
        var p = s.profile(); p.basePath = "/Library/Rawkive"
        #expect(throws: PlanError.protected("/Library/Rawkive")) { try s.plan(p) }
    }
}

@Suite struct SecondCopy {
    final class Two {
        let s: Sandbox, other: URL
        var p: Profile
        init() throws { s = try Sandbox(); other = s.base.appendingPathComponent("other"); p = s.profile(); p.backups = [BackupPlace(path: other.path)] }
        func copies(_ root: URL) -> [String] { ((FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String]) ?? []).filter { !URL(fileURLWithPath: $0).pathExtension.isEmpty }.sorted() }
        /// Like the app: looks for what is there, then copies the rest.
        func run(_ project: String = "Projekt", remove: Bool = false) throws -> (result: CopyResult, plan: [PlannedGroup]) {
            let c = try CardScanner.scan(s.card), plan = try s.plan(p, project: project)
            let found = try Dictionary(uniqueKeysWithValues: KnownCopies.roots(c, p, cardID: "C").map { ($0.path, try KnownCopies.search($0, for: c.files, card: s.card, cancel: CancelToken())) })
            func known(_ b: BackupPlace?) throws -> [String: String] { try KnownCopies.skipped(c, p, cardID: "C", in: b, ledger: [:], found: found) }
            return (CopyEngine().run(plan, known: try known(nil), backups: try p.backups.map(known), order: p.backupOrder, verifyKnown: remove, cancel: CancelToken()) { _ in }, plan)
        }
    }

    @Test func bothPlacesGetTheSameFiles() throws {
        let t = try Two(); try t.s.put("DCIM/a.jpg"); try t.s.put("DCIM/a.arw"); try t.s.put("DCIM/b.mp4", String(repeating: "x", count: 9_000_000))
        var last = WorkProgress()
        let plan = try t.s.plan(t.p), r = CopyEngine().run(plan, cancel: CancelToken()) { last = $0 }
        #expect(r.isComplete && r.copied == 3 && r.verified.count == 3 && r.verified.allSatisfy { $0.backupCopies.count == 1 })
        #expect(t.copies(t.other) == t.copies(t.s.target) && t.copies(t.other).count == 3)
        for f in t.copies(t.other) { #expect(try Data(contentsOf: t.other.appendingPathComponent(f)) == Data(contentsOf: t.s.target.appendingPathComponent(f))) }
        #expect(last.doneBytes == last.totalBytes && last.doneFiles == 3 && r.copiedBytes == last.size && last.totalBytes == last.size * 4)
        #expect(r.copies.values.allSatisfy { $0.count == 2 })
        let again = try t.run().result
        #expect(again.copied == 0 && again.alreadyThere == 3)
    }

    @Test func aMissingSecondCopyIsMadeLater() throws {
        let t = try Two(); try t.s.put("DCIM/a.jpg"); try t.s.put("DCIM/b.jpg")
        let backups = t.p.backups; t.p.backups = []; _ = try t.run("Hochzeit"); t.p.backups = backups
        let r = try t.run("Ganz anders").result
        #expect(r.isComplete && r.copied == 2)
        #expect(t.copies(t.s.target) == ["Hochzeit/Fotos/a.jpg", "Hochzeit/Fotos/b.jpg"], "The first copy is not made again")
        #expect(t.copies(t.other) == t.copies(t.s.target), "The second one follows the first")
        try FileManager.default.removeItem(at: t.s.target.appendingPathComponent("Hochzeit/Fotos/a.jpg"))
        #expect(try t.run("Hochzeit").result.copied == 1)
        #expect(t.copies(t.other) == t.copies(t.s.target))
    }

    @Test func theSecondCopyNeverCountsAsTheFirst() throws {
        let t = try Two(); try t.s.put("DCIM/a.jpg"); _ = try t.run()
        let c = try CardScanner.scan(t.s.card), path = t.other.appendingPathComponent("Projekt/Fotos/a.jpg").path
        t.p.skipAnywhere = true
        #expect(try KnownCopies.skipped(c, t.p, cardID: "C", ledger: [c.files[0].ledgerKey: [path]], found: [:]).isEmpty)
        #expect(try KnownCopies.skipped(c, t.p, cardID: "C", in: t.p.backups[0], ledger: [c.files[0].ledgerKey: [path]], found: [:]).count == 1)
    }

    @Test func aFailingSecondDriveKeepsTheFirstCopyAndTheCard() throws {
        let t = try Two(); try t.s.put("DCIM/a.jpg"); try t.s.put("DCIM/b.jpg")
        try FileManager.default.createDirectory(at: t.other, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: t.other.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: t.other.path) }
        let (r, plan) = try t.run(remove: true)
        #expect(!r.isComplete && r.copied == 2 && r.failures.count == 2 && r.backupFailures() == 2 && r.mainFailures == 0)
        #expect(t.copies(t.s.target).count == 2 && r.verified.isEmpty && CardCleaner.removable(after: r, plan: plan).isEmpty)
    }

    @Test func originalsNeedBothCopies() throws {
        let t = try Two(); for n in ["a", "b", "c"] { try t.s.put("DCIM/\(n).jpg") }
        _ = try t.run()
        // Damaged without a trace in size and time.
        let bad = t.other.appendingPathComponent("Projekt/Fotos/b.jpg"), date = try FileManager.default.attributesOfItem(atPath: bad.path)[.modificationDate]!
        var data = try Data(contentsOf: bad); data[data.count - 1] ^= 1; try data.write(to: bad); try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: bad.path)
        let plan = try t.s.plan(t.p), ids = Dictionary(uniqueKeysWithValues: plan.flatMap(\.files).map { ($0.file.id, $0) })
        let r = CopyEngine().run(plan, known: ids.mapValues { $0.url(suffix: 1).path }, backups: [ids.mapValues { $0.url(in: t.p.backups[0], suffix: 1).path }], verifyKnown: true, cancel: CancelToken()) { _ in }
        #expect(r.isComplete && r.copied == 1 && r.alreadyThere == 2, "The damaged one is copied again under a new name")
        let pairs = CardCleaner.removable(after: r, plan: plan)
        #expect(pairs.count == 3 && pairs.first { $0.source.name == "b.jpg" }?.backupCopies.first?.lastPathComponent == "b_2.jpg")
        try FileManager.default.removeItem(at: t.other.appendingPathComponent("Projekt/Fotos/c.jpg"))
        let d = CardCleaner.delete(pairs, cardRoot: t.s.card, requireOtherVolume: false)
        #expect(d.deleted == 2 && d.kept == [FileFailure(path: "DCIM/c.jpg", reason: "backup: copy changed or missing")])
        #expect(t.s.has("DCIM/c.jpg", in: t.s.card))
    }

    @Test func checkingContentsNeedsBothPlaces() throws {
        let t = try Two(); try t.s.put("DCIM/a.jpg"); try t.s.put("DCIM/b.jpg"); _ = try t.run()
        try FileManager.default.removeItem(at: t.other.appendingPathComponent("Projekt/Fotos/b.jpg"))
        let c = try CardScanner.scan(t.s.card)
        let both = try CardCleaner.compare(c, with: [t.s.target], backups: [t.other], cancel: CancelToken()) { _ in }
        #expect(both.removable.map(\.source.name) == ["a.jpg"])
        #expect(try CardCleaner.compare(c, with: [t.s.target], cancel: CancelToken()) { _ in }.removable.count == 2)
    }

    @Test func spaceAndWrongFolders() throws {
        let t = try Two(); try t.s.put("DCIM/a.jpg", "12345")
        #expect(try CopyEngine().space(t.s.plan(t.p)).map(\.needed) == [10], "Both copies on one drive need room twice")
        for path in [t.s.target.path, t.s.target.path + "/Kopie", t.s.base.path] { t.p.backups = [BackupPlace(path: path)]; #expect(throws: PlanError.backupOverlaps) { try t.s.plan(t.p) } }
        t.p.backups = [BackupPlace(path: t.s.card.path + "/x")]; #expect(throws: PlanError.destinationOnCard) { try t.s.plan(t.p) }
        t.p.backups = [BackupPlace(path: "/Volumes/Gibt es nicht \(UUID())/x")]; #expect(throws: PlanError.self) { try t.s.plan(t.p) }
        var p = Profile(name: "A"); p.backups = [BackupPlace(path: "/h/a/Zwei")]
        let mine = SharedConfig(settings: AppSettings(), profiles: [p], home: "/h/a")
        #expect(mine.profiles[0].backups[0].path == "~/Zwei" && mine.local(home: "/h/b").profiles[0].backups[0].path == "/h/b/Zwei")
        p.backups = []
        #expect(SharedConfig.risks(from: mine, to: SharedConfig(settings: AppSettings(), profiles: [p], home: "/h/a")) == [.noBackup(template: "A", path: "~/Zwei")])
    }
}

@Suite struct Reports {
    @Test func theReportNeverNamesAnything() throws {
        let s = try Sandbox()
        try s.put("DCIM/GeheimAuftrag.JPG"); try s.put("DCIM/GeheimAuftrag.geheimendung"); try s.put("DCIM/GeheimClip.MP4")
        var p = s.profile(); p.name = "GeheimVorlage"; p.backups = [BackupPlace(path: "/Volumes/GeheimPlatte/x", layout: .card)]; p.cardPaths = ["GeheimKarte": "/GeheimPfad"]
        var d = Diagnostics()
        d.version = "1.2.3"; d.settings.customExtensions = ["geheim": .photo]; d.settings.compareFolders = ["/GeheimPfad"]
        d.cards = [(try CardScanner.scan(s.card), p, Diagnostics.Drive(s.card), false)]
        d.history = [HistoryEntry(kind: .copy, card: "GeheimKarte", profile: "GeheimVorlage", project: "GeheimProjekt", copied: 2, folders: ["/GeheimPfad"], failures: [
            FileFailure(path: "GeheimDatei", reason: "checksum mismatch"), FileFailure(path: "GeheimDatei", reason: FileFailure.backup + "No space left on device", place: "/GeheimPfad"),
            FileFailure(path: "GeheimDatei", reason: "The file “GeheimDatei” could not be saved."), FileFailure(path: "x", reason: "nicht lesbar")])]
        let text = d.text
        #expect(!text.lowercased().contains("geheim"), "\(text)")
        #expect(!text.contains(NSUserName()) && !text.contains("/") && !text.contains(s.base.lastPathComponent), "\(text)")
        #expect(text.contains("Rawkive 1.2.3") && text.contains("jpg 1") && text.contains("Unknown files: other 1") && text.contains("Backup 1, like the card: not connected"))
        #expect(text.contains("checksum mismatch 1") && text.contains("backup: No space left on device 1") && text.contains("other 1") && text.contains("could not be read 1"), "\(text)")
    }

    @Test func theReportTellsWhatIsWrong() throws {
        let s = try Sandbox()
        try s.put("DCIM/DJI_20240131101530_0001_D.MP4"); try s.put("DCIM/a.cine"); try s.put("DCIM/b.geheim"); try s.put("notes.txt")
        let old = try s.put("DCIM/GX010001.MP4")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_451_606_400 + 86400)], ofItemAtPath: old.path)
        var p = s.profile(); p.folders = .tree([.project, .day], projectName: "Geheim_{date}_{project}", folders: [])
        var d = Diagnostics()
        d.cards = [(try CardScanner.scan(s.card), p, nil, false)]
        d.unread = [(.notACard, nil)]
        d.blocked = [Diagnostics.code(PlanError.notConnected("GeheimPlatte")), Diagnostics.code(NotEnoughSpace(volume: "/Volumes/Geheim", needed: 2, available: 1))]
        d.history = [HistoryEntry(kind: .copy, card: "Geheim", copied: 1, bytes: 1_000_000_000, seconds: 10)]
        let text = d.text
        #expect(!text.lowercased().contains("geheim"), "\(text)")
        for part in ["2 days, years 2016 to 2024", "file name 1", "file system 1", "cine 1", "other 1", "not copied: txt 1", "with date + project + day",
                     "Drive not recognized as a card", "drive not connected, not enough space", "in 10 s (100 MB/s)"] { #expect(text.contains(part), "\(part) is missing in:\n\(text)") }
        #expect(!text.contains("No card connected"))
    }

    @Test func aFolderThatCannotBeMadeHasAReason() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg")
        chmod(s.target.path, 0o555); defer { chmod(s.target.path, 0o755) }
        let (result, _) = try s.run(s.profile())
        #expect(result.failures.map(\.reason) == ["Permission denied"])
        #expect(Diagnostics.reason(result.failures[0].reason) == "Permission denied")
    }
}

/// The hand-over to other apps existed up to 0.21.3.
@Suite struct RemovedHandOver {
    @Test func oldTemplatesStayComplete() throws {
        func json(_ editor: String) -> String { #"{"name":"Dreh","basePath":"/A","renameEnabled":true,"openIn":"\#(editor)"}"# }
        for editor in ["resolve", "lightroom"] {
            let old = try JSONDecoder().decode(Profile.self, from: Data(json(editor).utf8))
            #expect(old.name == "Dreh" && old.basePath == "/A" && old.renameEnabled)
        }
        // The same in a file for several Macs.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"version":5,"settings":{},"profiles":[\#(json("resolve")),\#(json("lightroom"))]}"#.utf8).write(to: file)
        let shared = try #require(try SharedConfig.read(file))
        #expect(shared.profiles.count == 2 && shared.profiles.allSatisfy { $0.basePath == "/A" })
    }

    @Test func removesOnlyItsOwnPlugIn() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let modules = "Adobe/Lightroom/Modules/"
        func put(_ path: String, _ text: String = "x") throws {
            let u = support.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
        }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: support.appendingPathComponent(path).path) }
        #expect(!OldPlugIn.remove(from: support))

        // A plug-in of the same name from someone else stays.
        try put(modules + "Rawkive.lrplugin/Info.lua", "return { LrToolkitIdentifier = \"com.example.other\" }")
        #expect(!OldPlugIn.remove(from: support) && exists(modules + "Rawkive.lrplugin/Info.lua"))

        try put(modules + "Rawkive.lrplugin/Info.lua", "return { LrToolkitIdentifier = \"io.github.tmo-systems.rawkive.lightroom\" }")
        for p in [modules + "Rawkive.lrplugin/Jobs.lua", modules + "Other.lrplugin/Info.lua", "Rawkive/Lightroom/1.job", "Rawkive/profiles.json"] { try put(p) }
        #expect(OldPlugIn.remove(from: support))
        #expect(!exists(modules + "Rawkive.lrplugin") && !exists("Rawkive/Lightroom"))
        #expect(exists(modules + "Other.lrplugin/Info.lua") && exists("Rawkive/profiles.json"))

        // Something unknown next to the jobs stays, too.
        try put("Rawkive/Lightroom/1.job"); try put("Rawkive/Lightroom/note.txt")
        OldPlugIn.remove(from: support)
        #expect(!exists("Rawkive/Lightroom/1.job") && exists("Rawkive/Lightroom/note.txt"))
    }
}

/// Parts of a card.
@Suite struct Choosing {
    /// Three days, one picture protected in the camera.
    private func card() throws -> Sandbox {
        let s = try Sandbox()
        for (day, n) in [(1, 1), (2, 2), (3, 3)] { for i in 0..<n { for e in ["ARW", "JPG"] {
            let u = try s.put("DCIM/100MSDCF/D\(day)_\(i).\(e)")
            try FileManager.default.setAttributes([.modificationDate: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 5, day: day, hour: 23, minute: 30).date!], ofItemAtPath: u.path)
        } } }
        try s.put("PRIVATE/DATABASE/DATABASE.BIN"); try s.put("PRIVATE/SONY/SONYCARD.IND"); try s.put("PRIVATE/M4ROOT/MEDIAPRO.XML"); try s.put("notes.xyz"); try s.put("evil.command")
        #expect(chflags(s.card.appendingPathComponent("DCIM/100MSDCF/D2_1.JPG").path, UInt32(UF_IMMUTABLE)) == 0)
        return s
    }
    private func unlock(_ s: Sandbox) { chflags(s.card.appendingPathComponent("DCIM/100MSDCF/D2_1.JPG").path, 0) }
    private func names(_ c: CardContents) -> [String] { c.files.map(\.name).sorted() }

    @Test func daysAndProtection() throws {
        let s = try card(); defer { unlock(s) }
        let c = try CardScanner.scan(s.card)
        var p = s.profile()
        #expect(c.days(p).map(\.day) == ["2026-05-01", "2026-05-02", "2026-05-03"] && c.days(p).map(\.files) == [2, 4, 6])
        #expect(c.chosen(p).files.count == c.files.count)
        p.days = .last
        #expect(names(c.chosen(p)) == ["D3_0.ARW", "D3_0.JPG", "D3_1.ARW", "D3_1.JPG", "D3_2.ARW", "D3_2.JPG"])
        p.days = .today
        #expect(c.chosen(p).files.isEmpty)
        #expect(names(c.chosen(p, today: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 5, day: 1, hour: 8).date!)) == ["D1_0.ARW", "D1_0.JPG"])
        // The RAW goes along although only the JPG is protected.
        p.days = .all; p.onlyProtected = true
        #expect(names(c.chosen(p)) == ["D2_1.ARW", "D2_1.JPG"] && c.days(p).map(\.day) == ["2026-05-02"])
        // The newest day with a protected picture, not the newest day.
        p.days = .last
        #expect(names(c.chosen(p)) == ["D2_1.ARW", "D2_1.JPG"])
        p.onlyProtected = false
        #expect(names(c.chosen(p, days: ["2026-05-01", "2026-05-02"])).count == 6 && c.chosen(p, days: []).files.isEmpty)
    }

    @Test func onlyWhatWasImportedMayGo() throws {
        let s = try card(); defer { unlock(s) }
        var p = s.profile(); p.wholeCard = true
        let c = try CardScanner.scan(s.card)
        func go(_ days: Set<String>?) throws -> [String] {
            let plan = try PathPlanner(profile: p, project: "A", device: .camera, cardID: "C", fallbackDeviceName: "K").plan(c.chosen(p, days: days))
            let r = CopyEngine().run(plan, cancel: CancelToken()) { _ in }
            #expect(r.isComplete)
            return CardCleaner.removable(after: r, plan: plan).map(\.source.name).sorted()
        }
        #expect(try go(["2026-05-01"]) == ["D1_0.ARW", "D1_0.JPG"])
        // D2_1 is protected, so both of its files stay.
        #expect(try go(["2026-05-02"]) == ["D2_0.ARW", "D2_0.JPG"])
        p.layout = .card
        let all = try go(nil)
        #expect(!all.contains { $0.hasPrefix("D2_1") || $0.hasSuffix("BIN") || $0.hasSuffix("IND") || $0.hasSuffix("xyz") } && all.contains("D3_0.ARW"))
        // The same after a comparison.
        let compared = try CardCleaner.compare(c, with: [s.target], cancel: CancelToken()) { _ in }
        #expect(compared.protected == 2 && !compared.removable.contains { $0.source.name.hasPrefix("D2_1") } && !compared.removable(cloud: true).contains { $0.source.name.hasPrefix("D2_1") } && !compared.removable.isEmpty)
    }

    @Test func protectedOnesGoOnlyIfWanted() throws {
        let s = try card(); defer { unlock(s) }
        let c = try CardScanner.scan(s.card), plan = try planner(s.profile()).plan(c)
        let r = CopyEngine().run(plan, cancel: CancelToken()) { _ in }, locked = s.card.appendingPathComponent("DCIM/100MSDCF/D2_1.JPG")
        let all = CardCleaner.removable(after: r, plan: plan, protected: true)
        #expect(all.contains { $0.source.name == "D2_1.JPG" } && all.contains { $0.source.name == "D2_1.ARW" })
        // Even in the list, the marked file stays without permission.
        let pair = all.filter { $0.source.name == "D2_1.JPG" }
        let kept = CardCleaner.delete(pair, cardRoot: s.card, requireOtherVolume: false)
        #expect(kept.deleted == 0 && kept.kept.map(\.reason) == ["protected in the camera"] && FileManager.default.fileExists(atPath: locked.path))
        // A copy that is gone keeps the original and its mark.
        let copy = pair[0].copy, aside = copy.appendingPathExtension("x")
        try FileManager.default.moveItem(at: copy, to: aside)
        #expect(CardCleaner.delete(pair, cardRoot: s.card, protected: true, requireOtherVolume: false).deleted == 0)
        #expect(try locked.resourceValues(forKeys: [.isUserImmutableKey]).isUserImmutable == true)
        try FileManager.default.moveItem(at: aside, to: copy)
        let compared = try CardCleaner.compare(c, with: [s.target], cancel: CancelToken()) { _ in }
        #expect(compared.removable(cloud: false, protected: true).count == compared.removable.count + 2)
        #expect(CardCleaner.delete(pair, cardRoot: s.card, protected: true, requireOtherVolume: false).deleted == 1 && !FileManager.default.fileExists(atPath: locked.path))
    }

    private func planner(_ p: Profile, _ project: String = "Hochzeit", card: String = "SONY_A") -> PathPlanner {
        var x = PathPlanner(profile: p, project: project, device: .camera, cardID: "C", fallbackDeviceName: "K"); x.cardName = card; return x
    }
    private func copy(_ s: Sandbox, _ p: Profile, card: String = "SONY_A") throws -> CopyResult {
        CopyEngine().run(try planner(p, card: card).plan(CardScanner.scan(s.card).chosen(p)), cancel: CancelToken()) { _ in }
    }

    @Test func theCardStaysAsItIs() throws {
        let s = try card(); defer { unlock(s) }
        var p = s.profile(); p.layout = .card; p.renameEnabled = true
        p.places = [Place(categories: [.raw], path: s.base.appendingPathComponent("raw").path)]
        let r = try copy(s, p)
        #expect(r.isComplete)
        for f in ["DCIM/100MSDCF/D1_0.ARW", "DCIM/100MSDCF/D2_1.JPG", "PRIVATE/DATABASE/DATABASE.BIN", "PRIVATE/SONY/SONYCARD.IND", "PRIVATE/M4ROOT/MEDIAPRO.XML", "notes.xyz"] { #expect(s.has("Hochzeit/SONY_A/" + f), "\(f)") }
        // Nothing that could be run comes from a card, no folders for types, and nothing outside.
        #expect(!s.has("Hochzeit/SONY_A/evil.command") && !s.has("Hochzeit/RAW") && !s.has("raw", in: s.base))
        #expect(try planner(p).emptyFolders(planner(p).plan(CardScanner.scan(s.card))).isEmpty)
        // Copies are not locked, or nobody could tidy up the project.
        #expect(FileManager.default.isDeletableFile(atPath: s.target.appendingPathComponent("Hochzeit/SONY_A/DCIM/100MSDCF/D2_1.JPG").path))

        // Again, with a list of clips that the camera has changed: the same folder, and nothing is lost.
        try s.put("PRIVATE/M4ROOT/MEDIAPRO.XML", "a longer list of clips"); try s.put("DCIM/100MSDCF/D4_0.JPG")
        let again = try copy(s, p)
        #expect(again.isComplete && again.copied == 2 && s.has("Hochzeit/SONY_A/DCIM/100MSDCF/D4_0.JPG") && s.has("Hochzeit/SONY_A/PRIVATE/M4ROOT/MEDIAPRO_2.XML") && !s.has("Hochzeit/SONY_A 2"))

        // Without those files.
        p.wholeCard = false
        let plan = try planner(p, "Ohne").plan(CardScanner.scan(s.card).chosen(p))
        #expect(!plan.flatMap(\.files).contains { $0.file.isExtra })
    }

    @Test func cardsWithoutAFolderOfTheirOwnNeverMix() throws {
        let s = try Sandbox(), t = try Sandbox()
        try s.put("DCIM/A.JPG", "one"); try t.put("DCIM/B.JPG", "two"); try t.put("DCIM/A.JPG", "another picture")
        var p = s.profile(); p.layout = .card; p.cardFolder = false
        #expect(try copy(s, p).isComplete && s.has("Hochzeit/DCIM/A.JPG"))
        #expect(try copy(t, p, card: "SONY_B").isComplete)
        #expect(s.has("Hochzeit/SONY_B/DCIM/A.JPG") && s.has("Hochzeit/SONY_B/DCIM/B.JPG") && !s.has("Hochzeit/DCIM/B.JPG"))
        #expect(s.text("Hochzeit/DCIM/A.JPG") == "one")
    }

    @Test func backupsOfTheWholeCard() throws {
        let s = try card(); defer { unlock(s) }
        let one = s.base.appendingPathComponent("one"), two = s.base.appendingPathComponent("two"), sorted = s.base.appendingPathComponent("sorted")
        var p = s.profile()
        p.backups = [BackupPlace(path: sorted.path), BackupPlace(path: one.path, layout: .card), BackupPlace(path: two.path, layout: .card)]
        let c = try CardScanner.scan(s.card).chosen(p), x = planner(p), plan = try x.plan(c), extra = x.extras(c, for: plan)
        #expect(extra.count == 3 && c.unknownFiles == ["evil.command"])
        var r = CopyEngine().run(plan, cancel: CancelToken()) { _ in }
        let before = r.copied
        r.add(extras: CopyEngine().run(extra, cancel: CancelToken()) { _ in }, place: one.path)
        #expect(r.isComplete && r.copied == before + 3)
        for b in [one, two] { #expect(s.has("Hochzeit/SONY_A/PRIVATE/DATABASE/DATABASE.BIN", in: b) && s.has("Hochzeit/SONY_A/DCIM/100MSDCF/D1_0.JPG", in: b)) }
        #expect(!s.allTargetFiles().contains { $0.hasSuffix(".BIN") } && !s.has("Hochzeit/SONY_A", in: sorted))
        // A drive that takes nothing is a problem of the backup and not of the main place.
        try FileManager.default.removeItem(at: one); try s.put("one", "a file", in: s.base)
        var broken = CopyResult(); broken.add(extras: CopyEngine().run(extra, cancel: CancelToken()) { _ in }, place: one.path)
        #expect(!broken.isComplete && broken.mainFailures == 0 && broken.backupFailures(one.path) == 3)
        // Part of a card has no use for them.
        p.days = .last
        #expect(try x.extras(CardScanner.scan(s.card).chosen(p), for: plan).isEmpty)
        // The main place like the card, and a backup like the project: both look the same.
        p = s.profile(); p.layout = .card; p.backups = [BackupPlace(path: sorted.path)]
        #expect(try copy(s, p).isComplete && s.has("Hochzeit/SONY_A/PRIVATE/SONY/SONYCARD.IND", in: sorted) && s.has("Hochzeit/SONY_A/DCIM/100MSDCF/D1_0.JPG", in: sorted))
    }

    @Test func templatesKeepTheirChoice() throws {
        var p = Profile(name: "A"); p.layout = .card; p.cardFolder = false; p.wholeCard = false; p.days = .last; p.onlyProtected = true; p.deleteProtected = true; p.warnProtected = false
        #expect(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(p)) == p)
        let old = try JSONDecoder().decode(Profile.self, from: Data(#"{"name":"Alt","basePath":"/A"}"#.utf8))
        #expect(old.layout == .project && old.cardFolder && old.wholeCard && old.days == .all && !old.onlyProtected && !old.isPartial && !old.deleteProtected && old.warnProtected)
        // A shared file must not leave out recordings unnoticed.
        var q = old; q.days = .last
        let a = SharedConfig(settings: AppSettings(), profiles: [old]), b = SharedConfig(settings: AppSettings(), profiles: [q])
        #expect(SharedConfig.risks(from: a, to: b) == [.partial(template: "Alt")] && SharedConfig.risks(from: b, to: b).isEmpty)
        var d = old; d.deleteProtected = true
        let e = SharedConfig(settings: AppSettings(), profiles: [d]); d.warnProtected = false
        let f = SharedConfig(settings: AppSettings(), profiles: [d])
        #expect(SharedConfig.risks(from: a, to: e) == [.deletesProtected(template: "Alt")] && SharedConfig.risks(from: e, to: f) == [.noWarning(template: "Alt")] && SharedConfig.risks(from: f, to: e).isEmpty)
    }

    @Test func rulesForDevicesStillApply() throws {
        let s = try Sandbox(); try s.put("DCIM/A.JPG"); try s.put("DCIM/B.MP4")
        var p = s.profile(); p.layout = .card; p.mode = .rules
        let drone = s.base.appendingPathComponent("drone")
        // The first rule is for one type only and would split the card.
        p.rules = [DestinationRule(category: .video, path: s.base.appendingPathComponent("video").path), DestinationRule(device: .camera, path: drone.path)]
        #expect(try copy(s, p).isComplete && s.has("Hochzeit/SONY_A/DCIM/A.JPG", in: drone) && s.has("Hochzeit/SONY_A/DCIM/B.MP4", in: drone) && !s.has("video", in: s.base))
    }
}

/// Files that belong to no recording, and small versions that cameras make for themselves.
@Suite struct Companions {
    private func template(_ s: Sandbox, rest: Bool = false) -> Profile {
        var p = s.profile()
        p.folders = [FolderNode(name: "{date}_{project}", takesRest: rest, children: [FolderNode(name: "Video", categories: [.video])])]
        return p
    }
    private func names(_ s: Sandbox) -> [String] { s.allTargetFiles().map { $0.replacing(/^[0-9-]{10}_/, with: "") }.sorted() }

    @Test func nothingLandsBesideTheProject() throws {
        let s = try Sandbox()
        try s.put("PRIVATE/M4ROOT/CLIP/C0001.MP4"); try s.put("PRIVATE/M4ROOT/CLIP/C0001M01.XML"); try s.put("PRIVATE/M4ROOT/THMBNL/C0001T01.JPG")
        try s.put("PRIVATE/M4ROOT/MEDIAPRO.XML"); try s.put("DCIM/A.WAV")
        #expect(try s.run(template(s)).0.isComplete)
        #expect(names(s) == ["Projekt/A.WAV", "Projekt/MEDIAPRO.XML", "Projekt/Video/C0001.MP4", "Projekt/Video/C0001M01.XML", "Projekt/Video/C0001T01.JPG"])
        // A second import recognizes all of them.
        let c = try CardScanner.scan(s.card), found = [s.target.path: try KnownCopies.search(s.target, for: c.files, card: s.card, cancel: CancelToken())]
        #expect(try KnownCopies.skipped(c, template(s), cardID: "C", ledger: [:], found: found).count == 5)
    }

    @Test func aFolderForEverythingElseStillWins() throws {
        let s = try Sandbox(); try s.put("DCIM/A.MP4"); try s.put("DCIM/B.WAV")
        var p = template(s); p.folders[0].children.append(FolderNode(name: "Rest", takesRest: true))
        _ = try s.run(p)
        #expect(names(s) == ["Projekt/Rest/B.WAV", "Projekt/Video/A.MP4"])
        var plain = s.profile(); plain.folders = [FolderNode(name: "Video", categories: [.video])]
        #expect(try s.plan(plain).flatMap(\.files).map(\.folder.lastPathComponent).sorted() == [s.target.lastPathComponent, "Video"].sorted(), "Without a project the main folder is right")
    }

    @Test(arguments: [true, false]) func strayFilesFollowRecordingsWithAPlaceOfTheirOwn(_ main: Bool) throws {
        let s = try Sandbox(), videos = s.base.appendingPathComponent("videos")
        try s.put("PRIVATE/M4ROOT/CLIP/C0001.MP4"); try s.put("PRIVATE/M4ROOT/MEDIAPRO.XML")
        var p = s.profile(); p.folders = []; if !main { p.basePath = "" }
        var place = Place(); place.path = videos.path; place.categories = [.video]
        place.folders = [FolderNode(name: "{year}", children: [FolderNode(name: "{project}", children: [FolderNode(name: "Clips", categories: [.video])])])]
        p.places = [place]
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: s.card.appendingPathComponent("PRIVATE/M4ROOT/CLIP/C0001.MP4").path)
        #expect(try s.run(p).0.isComplete && s.has("2017/Projekt/MEDIAPRO.XML", in: videos) && s.has("2017/Projekt/Clips/C0001.MP4", in: videos))
    }

    @Test func thumbnailsAndPreviewVideosHaveSwitchesOfTheirOwn() throws {
        let s = try Sandbox()
        for f in ["PRIVATE/M4ROOT/CLIP/C0001.MP4", "PRIVATE/M4ROOT/THMBNL/C0001T01.JPG", "PRIVATE/M4ROOT/SUB/C0001S03.MP4", "XDROOT/Clip/D1.MXF", "XDROOT/Thmbnl/D1T01.JPG", "XDROOT/Sub/D1S03.MP4",
                  "DCIM/100GOPRO/GX010001.MP4", "DCIM/100GOPRO/GX010001.THM", "DCIM/100GOPRO/GL010001.LRV", "DCIM/DJI_001/DJI_0007.MP4", "DCIM/DJI_001/DJI_0007.LRF", "MISC/THM/100/DJI_0007.THM", "MISC/THM/100/DJI_0007.SCR", "DCIM/100MSDCF/DSC1.JPG"] { try s.put(f) }
        let c = try CardScanner.scan(s.card)
        func names(_ fits: (MediaFile) -> Bool) -> Set<String> { Set(c.files.filter(fits).map(\.name)) }
        #expect(names(\.isThumbnail) == ["C0001T01.JPG", "D1T01.JPG", "GX010001.THM", "DJI_0007.THM", "DJI_0007.SCR"])
        #expect(names(\.isProxy) == ["C0001S03.MP4", "D1S03.MP4", "GL010001.LRV", "DJI_0007.LRF"])
        #expect(c.groups.first { $0.lead?.name == "DJI_0007.MP4" }?.files.count == 4 && c.groups.count == 5, "Thumbnails far away still belong to their recording")
        var p = s.profile(); p.skipThumbnails = true
        #expect(c.files.filter(p.includes).count == 9)
        p.skipPreviews = true
        #expect(Set(c.files.filter(p.includes).map(\.name)) == ["C0001.MP4", "D1.MXF", "GX010001.MP4", "DJI_0007.MP4", "DSC1.JPG"])
    }

    @Test func sharedNamesAreNotGuessed() throws {
        let s = try Sandbox()
        for f in ["DCIM/100/DJI_1.MP4", "DCIM/101/DJI_1.MP4", "MISC/THM/100/DJI_1.THM"] { try s.put(f) }
        #expect(try CardScanner.scan(s.card).groups.count == 3)
        _ = try s.run(template(s))
        #expect(names(s).contains("Projekt/DJI_1.THM"))
    }

    @Test func theOldSwitchCountsForBoth() throws {
        let old = try JSONDecoder().decode(Profile.self, from: Data(#"{"name":"A","skipPreviews":true}"#.utf8))
        #expect(old.skipPreviews && old.skipThumbnails)
        var new = Profile(name: "B"); new.skipThumbnails = true
        let back = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(new))
        #expect(back.skipThumbnails && !back.skipPreviews)
    }
}
