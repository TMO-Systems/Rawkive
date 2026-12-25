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
        var p = Profile(name: "Test", typeFolders: [
            TypeFolder(name: "Fotos", categories: [.photo]), TypeFolder(name: "RAW", categories: [.raw]),
            TypeFolder(name: "Videos", categories: [.video]), TypeFolder(name: "360", categories: [.spherical]),
        ])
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
        #expect(p.name == "Alt" && p.deleteAfterCopy == false && p.levels == [.project, .type])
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
        let key = try CardScanner.scan(s.card).files[0].ledgerKey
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
