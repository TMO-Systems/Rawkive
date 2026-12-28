import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CardScanner {
    static let skippedFolders: Set<String> = [
        ".Spotlight-V100", ".Trashes", ".fseventsd", ".TemporaryItems", ".DocumentRevisions-V100",
        "System Volume Information", "$RECYCLE.BIN",
    ]

    /// True if macOS or the permissions of the drive do not let Rawkive look inside.
    public static func isBlocked(_ root: URL) -> Bool {
        guard let folder = opendir(root.path) else { return errno == EPERM || errno == EACCES }
        closedir(folder)
        return false
    }

    /// Looks only at folder names, so it is fast enough to run whenever a volume appears.
    public static func looksLikeCameraCard(_ root: URL) -> Bool {
        let fm = FileManager.default
        guard let top = try? fm.contentsOfDirectory(atPath: root.path) else { return false }
        let names = Set(top.map { $0.uppercased() })
        // XDROOT, BPAV: Sony. CONTENTS: Canon and Panasonic. RDM, RDC: RED. The last ones are Zoom recorders.
        if !names.isDisjoint(with: ["DCIM", "MP_ROOT", "AVCHD", "M4ROOT", "XDROOT", "BPAV"]) { return true }
        if names.contains(where: { $0.hasSuffix(".RDM") || $0.hasSuffix(".RDC") }) { return true }
        if let own = top.first(where: { $0.uppercased() == "PRIVATE" }) {
            let inner = (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(own).path)) ?? []
            return !Set(inner.map { $0.uppercased() }).isDisjoint(with: ["AVCHD", "M4ROOT", "XDROOT", "PANA_GRP"])
        }
        return holdsOnlyRecordings(root)
    }

    /// Recorders and cinema cameras use no common folder names. Their cards hold nothing but recordings.
    /// Drives with finished projects also hold other files, so they are not taken for a card.
    static func holdsOnlyRecordings(_ root: URL) -> Bool {
        let telling: Set<String> = ["wav", "braw", "r3d", "crm", "mxf", "ari", "nev"]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return false }
        var found = false, looked = 0
        while let url = walker.nextObject() as? URL {
            if skippedFolders.contains(url.lastPathComponent) || walker.level > 4 { walker.skipDescendants(); continue }
            looked += 1
            // Enough to tell, and quick even on a slow card.
            if looked > 400 { break }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            let ext = url.pathExtension.lowercased()
            if telling.contains(ext) { found = true; continue }
            let category = FileTypes.lookup[ext]
            guard FileTypes.isHousekeeping(url.lastPathComponent) || category == .sidecar || category == .video || ["zoom", "hprj", "sys", "rmd", "cube", "bim", "smi", "cif", "xmp", ""].contains(ext) else { return false }
        }
        return found
    }

    /// DJI keeps the pictures of a panorama in "DCIM/PANORAMA/100_0001" and counts from 1 in every folder.
    static func setFolder(_ relativePath: String) -> (kind: String, key: String)? {
        let parts = relativePath.split(separator: "/").map(String.init)
        guard let i = parts.firstIndex(where: { ["PANORAMA", "HYPERLAPSE"].contains($0.uppercased()) }), parts.count > i + 2 else { return nil }
        return (parts[i].capitalized, parts[...(i + 1)].joined(separator: "/").uppercased())
    }

    public static func scan(_ root: URL, custom: [String: MediaCategory] = [:], cancel: CancelToken = CancelToken()) throws -> CardContents {
        let root = root.canonical
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .isUserImmutableKey]
        var unreadable: [String] = []
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { url, _ in
            if !skippedFolders.contains(url.lastPathComponent), !url.lastPathComponent.hasPrefix(".") { unreadable.append(url.path) }
            return true
        }) else { throw CocoaError(.fileReadUnknown) }

        var files: [MediaFile] = [], extras: [MediaFile] = []
        var unknown: [String] = []
        var ignored: [String: Int] = [:]
        // A damaged or prepared card can claim sizes that no card has.
        let most = (try? root.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity.map(Int64.init) ?? 1 << 50
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        while let url = walker.nextObject() as? URL {
            try cancel.check()
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if skippedFolders.contains(name) || name.hasPrefix(".") { walker.skipDescendants() }
                continue
            }
            // Damaged cards list files whose details cannot be read.
            if values == nil, !name.hasPrefix(".") { unreadable.append(url.path); continue }
            guard !name.hasPrefix("."), values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
            let path = url.path
            guard path.hasPrefix(prefix) else { unreadable.append(path); continue }
            let relative = String(path.dropFirst(prefix.count))
            let parents = Array(relative.split(separator: "/").map(String.init).dropLast())
            func file(_ category: MediaCategory, key: String, extra: Bool = false) -> MediaFile {
                MediaFile(url: url, relativePath: relative, category: category, size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate ?? .distantPast,
                          groupKey: key, isProtected: values?.isUserImmutable == true, isExtra: extra)
            }
            guard let category = FileTypes.category(name: name, parents: parents, custom: custom) else {
                if !FileTypes.programs.contains(url.pathExtension.lowercased()), Int64(values?.fileSize ?? 0) <= most { extras.append(file(.sidecar, key: "extra/" + relative, extra: true)) }
                if FileTypes.isHousekeeping(name) { ignored[url.pathExtension.lowercased(), default: 0] += 1 } else { unknown.append(relative) }
                continue
            }
            guard Int64(values?.fileSize ?? 0) <= most else { unreadable.append(path); continue }
            files.append(file(category, key: FileTypes.groupKey(relativePath: relative)))
        }

        var groups: [MediaGroup] = []
        for (key, members) in joined(Dictionary(grouping: files, by: \.groupKey)) {
            try cancel.check()
            let sorted = members.sorted { $0.relativePath < $1.relativePath }
            var group = MediaGroup(key: key, files: sorted, date: .distantPast, camera: nil)
            readDetails(of: &group)
            groups.append(group)
        }
        groups.sort { ($0.date, $0.key) < ($1.date, $1.key) }

        // Named after the first picture, so two flights never share a folder.
        var starts: [String: Date] = [:]
        for g in groups { if let f = g.lead, let s = setFolder(f.relativePath) { starts[s.key] = min(starts[s.key] ?? g.date, g.date) } }
        for i in groups.indices {
            if let f = groups[i].lead, let s = setFolder(f.relativePath), let start = starts[s.key] { groups[i].set = "\(s.kind)_\(PathPlanner.format(start, "yyyy-MM-dd"))_\(PathPlanner.format(start, "HHmmss"))" }
        }

        let model = goProModel(root) ?? mostCommon(groups.compactMap(\.camera))
        let device = detectDevice(files: files, model: model)
        for i in groups.indices where groups[i].camera == nil { groups[i].camera = model }
        return CardContents(root: root, groups: groups, unknownFiles: unknown.sorted(), device: device, model: model, unreadable: unreadable, ignored: ignored, extras: extras.sorted { $0.relativePath < $1.relativePath })
    }

    /// Some cameras keep the small versions far away from the recording, such as DJI in "MISC/THM". The name tells where they belong, unless several recordings share it.
    private static func joined(_ groups: [String: [MediaFile]]) -> [String: [MediaFile]] {
        let alone = groups.filter { $0.value.allSatisfy { $0.isThumbnail || $0.isProxy } }
        if alone.isEmpty { return groups }
        var owners: [String: Set<String>] = [:], result = groups
        for (key, files) in groups { for f in files where f.category != .sidecar { owners[f.stem.uppercased(), default: []].insert(key) } }
        for (key, files) in alone {
            guard let first = files.first, files.allSatisfy({ $0.stem.uppercased() == first.stem.uppercased() }), let owner = owners[first.stem.uppercased()], owner.count == 1 else { continue }
            result[owner.first!]! += files
            result[key] = nil
        }
        return result
    }

    // MARK: Details

    static func readDetails(of group: inout MediaGroup) {
        var dates: [(Date, DateSource)] = []
        for file in group.primaries.isEmpty ? group.files : group.primaries {
            if file.category == .photo || file.category == .raw || file.ext == "insp" {
                let (date, model) = imageDetails(file.url)
                if group.camera == nil { group.camera = model }
                if let date { dates.append((date, .contents)); continue }
            }
            dates.append(dateFromName(file.stem).map { ($0, .name) } ?? (file.modified, .fileSystem))
        }
        if group.camera == nil, let xml = group.files.first(where: { $0.ext == "xml" && $0.size < 1_000_000 }),
           let text = try? String(contentsOf: xml.url, encoding: .utf8),
           let m = text.firstMatch(of: /modelName="([^"]+)"/) {
            group.camera = tidy(String(m.1))
        }
        if let first = dates.min(by: { $0.0 < $1.0 }) { (group.date, group.dateSource) = first }
    }

    private static let bad = CharacterSet.controlCharacters.union(.illegalCharacters).union(.newlines)
    /// Names from a card are shown and become folders, so they are short and have no hidden characters.
    static func tidy(_ name: String) -> String? {
        let s = String(String.UnicodeScalarView(name.unicodeScalars.prefix(500).filter { !bad.contains($0) })).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : String(s.prefix(64))
    }

    /// The name of a file can lie. Only formats that cameras write are read any further.
    private static func isPhoto(_ source: CGImageSource) -> Bool {
        guard let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0) }) else { return false }
        return type.conforms(to: .rawImage) || [.jpeg, .heic, .heif, .png, .tiff].contains(where: type.conforms) || ["public.avif", "public.heif-standard"].contains(type.identifier)
    }

    static func imageDetails(_ url: URL) -> (Date?, String?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), isPhoto(source),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return (nil, nil) }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String ?? tiff?[kCGImagePropertyTIFFDateTime] as? String
        return (text.flatMap { parseDigits($0) }, (tiff?[kCGImagePropertyTIFFModel] as? String).flatMap(tidy))
    }

    // Reading a pattern takes longer than using it.
    nonisolated(unsafe) private static let nameDate = /(?:^|[^0-9])(20[0-9]{6})[_-]?([0-9]{6})(?:[^0-9]|$)/
    /// DJI_20240131101530_0001_D and VID_20240131_101530_00_001 carry the recording time in the name.
    static func dateFromName(_ stem: String) -> Date? {
        guard let m = stem.firstMatch(of: nameDate) else { return nil }
        return parseDigits(String(m.1) + String(m.2))
    }

    static func parseDigits(_ text: String) -> Date? {
        let d = text.filter { $0.isASCII && $0.isNumber }.prefix(14).compactMap(\.wholeNumberValue)
        guard d.count == 14 else { return nil }
        func n(_ r: Range<Int>) -> Int { d[r].reduce(0) { $0 * 10 + $1 } }
        let c = DateComponents(year: n(0..<4), month: n(4..<6), day: n(6..<8), hour: n(8..<10), minute: n(10..<12), second: n(12..<14))
        guard c.year! >= 1990, (1...12).contains(c.month!), (1...31).contains(c.day!), c.hour! < 24, c.minute! < 60, c.second! < 61 else { return nil }
        return Calendar(identifier: .gregorian).date(from: c)
    }

    static func goProModel(_ root: URL) -> String? {
        let file = root.appendingPathComponent("MISC/version.txt")
        guard let size = FileStamp(file)?.size, size < 65536, let text = try? String(contentsOf: file, encoding: .utf8),
              let m = text.firstMatch(of: /"camera type"\s*:\s*"([^"]+)"/) else { return nil }
        guard let name = tidy(String(m.1)) else { return nil }
        return name.localizedCaseInsensitiveContains("gopro") ? name : "GoPro " + name
    }

    static func mostCommon(_ values: [String]) -> String? {
        Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +).max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    static func detectDevice(files: [MediaFile], model: String?) -> DeviceKind {
        if files.contains(where: { $0.category == .spherical }) { return .spherical }
        let recordings = files.filter { $0.category != .sidecar }
        if !recordings.isEmpty, recordings.allSatisfy({ $0.category == .audio }) { return .recorder }
        let m = (model ?? "").uppercased()
        let names = files.map { $0.name.uppercased() }, goPro = /G[XH][0-9]{6}\.MP4/
        if m.contains("GOPRO") || m.hasPrefix("HERO") || names.contains(where: { $0.wholeMatch(of: goPro) != nil })
            || files.contains(where: { $0.relativePath.uppercased().contains("GOPRO/") }) { return .actionCam }
        if m.contains("OSMO") || m.contains("POCKET") || m.contains("ACTION") || m.contains("INSTA360") { return .actionCam }
        // DJI drones and Osmo cameras share their file names. Without a telling model, assume a drone.
        if names.contains(where: { $0.hasPrefix("DJI_") }) { return .drone }
        return files.contains { $0.category != .sidecar } ? .camera : .unknown
    }
}
