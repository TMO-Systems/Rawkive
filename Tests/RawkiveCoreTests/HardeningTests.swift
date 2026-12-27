import Foundation
import ImageIO
import Testing
@testable import RawkiveCore

/// Rare cases that could cost recordings.
@Suite struct RareCases {
    @Test func twoCardsAtOnceIntoOneProject() async throws {
        let a = try Sandbox(), b = try Sandbox()
        let big = String(repeating: "0123456789abcdef", count: 2_000_000)
        try a.put("DCIM/C0001.MP4", "A" + big); try b.put("DCIM/C0001.MP4", "B" + big)
        let p = a.profile(), one = try a.plan(p), two = try b.plan(p)
        async let x = Task.detached { CopyEngine().run(one, cancel: CancelToken()) { _ in } }.value
        async let y = Task.detached { CopyEngine().run(two, cancel: CancelToken()) { _ in } }.value
        let r = await [x, y]
        #expect(r.flatMap(\.failures) == [] && r.map(\.copied) == [1, 1])
    }

    /// Card readers and time zones move the time of a file. It is still the same recording.
    @Test(arguments: [1.0, 3600, -7200]) func aMovedTimeIsRecognized(_ shift: Double) throws {
        let s = try Sandbox(), file = try s.put("DCIM/a.jpg"), time = Date(timeIntervalSince1970: 1_700_000_001)
        func set(_ d: Date) throws { try FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: file.path) }
        try set(time)
        let copies = try s.run(s.profile()).0.copies
        try set(time + shift)
        let c = try CardScanner.scan(s.card)
        let found = [s.target.path: try KnownCopies.search(s.target, for: c.files, card: s.card, cancel: CancelToken())]
        #expect(try KnownCopies.skipped(c, s.profile(), cardID: "C", ledger: copies, found: found).count == 1)
    }

    /// The copy was edited between the comparison and the click on "Delete", and got its old time back.
    @Test func anEditedCopyKeepsTheOriginal() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "AAAA"); let copy = try s.put("a.jpg", "AAAA", in: s.target)
        let pairs = try CardCleaner.compare(CardScanner.scan(s.card), with: [s.target], cancel: CancelToken()) { _ in }.removable
        #expect(pairs.count == 1)
        let h = try FileHandle(forWritingTo: copy); try h.write(contentsOf: Data("ZZZZ".utf8)); try h.close()
        let old = timespec(tv_sec: pairs[0].copyStamp.modifiedSeconds, tv_nsec: pairs[0].copyStamp.modifiedNanoseconds)
        utimensat(AT_FDCWD, copy.path, [old, old], 0)
        #expect(CardCleaner.delete(pairs, cardRoot: s.card, requireOtherVolume: false).deleted == 0)
    }

    /// Labels and cloud services touch a file without changing its contents.
    @Test func aLabelledCopyStillCounts() throws {
        let s = try Sandbox()
        try s.put("DCIM/a.jpg", "AAAA"); let copy = try s.put("a.jpg", "AAAA", in: s.target)
        let pairs = try CardCleaner.compare(CardScanner.scan(s.card), with: [s.target], cancel: CancelToken()) { _ in }.removable
        chmod(copy.path, 0o600)
        #expect(CardCleaner.delete(pairs, cardRoot: s.card, requireOtherVolume: false).deleted == 1)
    }

    @Test func oneFileWithTwoNamesIsOneCopy() throws {
        let s = try Sandbox(), other = s.base.appendingPathComponent("other")
        try s.put("DCIM/a.jpg", "AAAA"); let copy = try s.put("a.jpg", "AAAA", in: s.target)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: copy, to: other.appendingPathComponent("a.jpg"))
        #expect(try CardCleaner.compare(CardScanner.scan(s.card), with: [s.target], backups: [other], cancel: CancelToken()) { _ in }.removable.isEmpty)
    }

    @Test func manyPicturesOfOneNameStayFast() throws {
        let s = try Sandbox()
        for i in 0..<1500 { let u = try s.put("DCIM/VID_20240131_1015_\(i).jpg", "\(i)"); try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: u.path) }
        var p = s.profile(); p.renameEnabled = true; p.renamePattern = "{date}_{project}"
        let plan = try s.plan(p), start = Date()
        #expect(CopyEngine().run(plan, cancel: CancelToken()) { _ in }.copied == 1500)
        #expect(Date().timeIntervalSince(start) < 8)
    }

    @Test func sonyKeepsDetailsNextToTheClip() throws {
        let s = try Sandbox()
        try s.put("XDROOT/Clip/Clip0001.MXF"); try s.put("XDROOT/Clip/Clip0001M01.XML"); try s.put("XDROOT/Sub/Clip0001S01.MP4")
        let c = try CardScanner.scan(s.card)
        #expect(c.groups.count == 1 && c.files.filter { $0.category == .sidecar }.count == 2)
    }

    @Test func filesTooLargeForTheDriveAreFoundBefore() {
        let s = DriveSpace(volume: "/Volumes/A", name: "A", needed: 5, available: 9, largest: 5, limit: 4)
        #expect(s.isEnough && s.largest > s.limit!)
    }
}

/// Cards, shared files and folders that were prepared to do harm, or are simply damaged.
@Suite struct HostileInput {
    private func config(_ p: [Profile]) -> SharedConfig { SharedConfig(settings: AppSettings(), profiles: p, home: "/h/a") }

    @Test func aSharedFileCannotQuietlyLeaveThingsOut() {
        var a = Profile(name: "A"); a.basePath = "/Volumes/X/A"; a.backups = [BackupPlace(path: "/Volumes/Y/A")]
        var b = a; b.excludedExtensions = ["arw"]
        #expect(SharedConfig.risks(from: config([a]), to: config([b])) == [.leavesOut(template: "A", types: "arw")])
        b = a; b.categories = [.photo]
        #expect(!SharedConfig.risks(from: config([a]), to: config([b])).isEmpty)
        // The same name with a new identifier.
        b = a; b.id = UUID(); b.backups = []
        #expect(SharedConfig.risks(from: config([a]), to: config([b])) == [.noBackup(template: "A", path: "/Volumes/Y/A")])
        b = a; b.basePath = "/Volumes/Z"; b.deleteAfterCopy = true
        #expect(SharedConfig.risks(from: config([a]), to: config([b])).first == .deletes(template: "A"))
    }

    @Test func aProjectIsNeverAProgram() throws {
        #expect(PathPlanner.clean("Hochzeit.app") == "Hochzeit-app" && PathPlanner.clean("v1.2 Final") == "v1.2 Final")
    }

    @Test func linksInsideTheLocationLeadNowhere() throws {
        let s = try Sandbox(); try s.put("DCIM/A.JPG")
        try FileManager.default.createDirectory(at: s.target.appendingPathComponent("Projekt"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: s.target.appendingPathComponent("Projekt/Fotos").path, withDestinationPath: NSHomeDirectory() + "/Library/Application Support")
        #expect(throws: PlanError.self) { try s.plan(s.profile()) }
    }

    @Test func onlyPhotosAreReadAsPhotos() throws {
        let s = try Sandbox()
        let image = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        for (type, read) in [("public.jpeg", true), ("public.tiff", true), ("com.adobe.photoshop-image", false), ("com.compuserve.gif", false)] {
            let u = try s.put("DCIM/X.JPG", "")
            let d = try #require(CGImageDestinationCreateWithURL(u as CFURL, type as CFString, 1, nil))
            CGImageDestinationAddImage(d, image, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Kamera"]] as CFDictionary)
            #expect(CGImageDestinationFinalize(d))
            #expect((CardScanner.imageDetails(u).1 == "Kamera") == read, "\(type)")
        }
    }

    @Test func namesFromTheCardAreShortAndClean() throws {
        let s = try Sandbox()
        try s.put("PRIVATE/M4ROOT/CLIP/C0001.MP4")
        try s.put("PRIVATE/M4ROOT/CLIP/C0001M01.XML", "<Device modelName=\"" + String(repeating: "A\n\u{202E}", count: 100_000) + "\"/>")
        let model = try #require(CardScanner.scan(s.card).model)
        #expect(model.count <= 64 && model.allSatisfy { $0 == "A" })
    }

    @Test func impossibleSizesAreDamage() throws {
        let s = try Sandbox()
        let u = try s.put("DCIM/A.MP4", ""); #expect(truncate(u.path, 28_855_583_159_353_344) == 0)
        let c = try CardScanner.scan(s.card)
        #expect(c.files.isEmpty && c.unreadable.count == 1)
    }

    @Test func numberedNamesNeverTakeForever() throws {
        let s = try Sandbox(); try s.put("DCIM/A.JPG")
        for n in [String(repeating: "a", count: 200), "１_Alt", "٢_Neu"] { try FileManager.default.createDirectory(at: s.target.appendingPathComponent(n), withIntermediateDirectories: true) }
        var p = s.profile(); let start = Date()
        p.folders = [FolderNode(name: String(repeating: "{camera}a", count: 8) + "{counter:001}!", takesRest: true)]
        _ = try s.plan(p)
        p.folders = [FolderNode(name: "{counter:1}_{project}", takesRest: true)]
        _ = try s.plan(p)
        #expect(Date().timeIntervalSince(start) < 2)
    }
}
