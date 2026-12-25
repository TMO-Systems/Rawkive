import Foundation
import ImageIO

public enum CardScanner {
    static let skippedFolders: Set<String> = [
        ".Spotlight-V100", ".Trashes", ".fseventsd", ".TemporaryItems", ".DocumentRevisions-V100",
        "System Volume Information", "$RECYCLE.BIN", "LOST.DIR",
    ]

    /// Looks only at folder names, so it is fast enough to run whenever a volume appears.
    public static func looksLikeCameraCard(_ root: URL) -> Bool {
        let fm = FileManager.default
        guard let top = try? fm.contentsOfDirectory(atPath: root.path) else { return false }
        let names = Set(top.map { $0.uppercased() })
        if names.contains("DCIM") || names.contains("MP_ROOT") || names.contains("AVCHD") || names.contains("M4ROOT") { return true }
        if let own = top.first(where: { $0.uppercased() == "PRIVATE" }) {
            let inner = (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(own).path)) ?? []
            return !Set(inner.map { $0.uppercased() }).isDisjoint(with: ["AVCHD", "M4ROOT", "XDROOT", "PANA_GRP"])
        }
        return false
    }

    public static func scan(_ root: URL, custom: [String: MediaCategory] = [:], cancel: CancelToken = CancelToken()) throws -> CardContents {
        let root = root.canonical
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var unreadable: [String] = []
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { url, _ in
            if !skippedFolders.contains(url.lastPathComponent) { unreadable.append(url.path) }
            return true
        }) else { throw CocoaError(.fileReadUnknown) }

        var files: [MediaFile] = []
        var unknown: [String] = []
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        while let url = walker.nextObject() as? URL {
            try cancel.check()
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if skippedFolders.contains(name) || name.hasPrefix(".") { walker.skipDescendants() }
                continue
            }
            guard !name.hasPrefix("."), values?.isSymbolicLink != true, values?.isRegularFile == true else { continue }
            let path = url.path
            guard path.hasPrefix(prefix) else { unreadable.append(path); continue }
            let relative = String(path.dropFirst(prefix.count))
            let parents = Array(relative.split(separator: "/").map(String.init).dropLast())
            guard let category = FileTypes.category(name: name, parents: parents, custom: custom) else {
                if !FileTypes.isHousekeeping(name) { unknown.append(relative) }
                continue
            }
            files.append(MediaFile(url: url, relativePath: relative, category: category,
                                   size: Int64(values?.fileSize ?? 0),
                                   modified: values?.contentModificationDate ?? .distantPast,
                                   groupKey: FileTypes.groupKey(relativePath: relative)))
        }

        var groups: [MediaGroup] = []
        for (key, members) in Dictionary(grouping: files, by: \.groupKey) {
            try cancel.check()
            let sorted = members.sorted { $0.relativePath < $1.relativePath }
            var group = MediaGroup(key: key, files: sorted, date: .distantPast, camera: nil)
            readDetails(of: &group)
            groups.append(group)
        }
        groups.sort { ($0.date, $0.key) < ($1.date, $1.key) }

        let model = goProModel(root) ?? mostCommon(groups.compactMap(\.camera))
        let device = detectDevice(files: files, model: model)
        for i in groups.indices where groups[i].camera == nil { groups[i].camera = model }
        return CardContents(root: root, groups: groups, unknownFiles: unknown.sorted(), device: device, model: model, unreadable: unreadable)
    }

    // MARK: Details

    static func readDetails(of group: inout MediaGroup) {
        var dates: [Date] = []
        for file in group.primaries.isEmpty ? group.files : group.primaries {
            if file.category == .photo || file.category == .raw || file.ext == "insp" {
                let (date, model) = imageDetails(file.url)
                if group.camera == nil { group.camera = model }
                if let date { dates.append(date); continue }
            }
            dates.append(dateFromName(file.stem) ?? file.modified)
        }
        if group.camera == nil, let xml = group.files.first(where: { $0.ext == "xml" && $0.size < 1_000_000 }),
           let text = try? String(contentsOf: xml.url, encoding: .utf8),
           let m = text.firstMatch(of: /modelName="([^"]+)"/) {
            group.camera = String(m.1)
        }
        group.date = dates.min() ?? .distantPast
    }

    static func imageDetails(_ url: URL) -> (Date?, String?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return (nil, nil) }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String ?? tiff?[kCGImagePropertyTIFFDateTime] as? String
        let model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return (text.flatMap { parseDigits($0) }, model?.isEmpty == false ? model : nil)
    }

    /// DJI_20240131101530_0001_D and VID_20240131_101530_00_001 carry the recording time in the name.
    static func dateFromName(_ stem: String) -> Date? {
        guard let m = stem.firstMatch(of: /(?:^|[^0-9])(20[0-9]{6})[_-]?([0-9]{6})(?:[^0-9]|$)/) else { return nil }
        return parseDigits(String(m.1) + String(m.2))
    }

    static func parseDigits(_ text: String) -> Date? {
        let d = text.filter(\.isNumber).prefix(14).compactMap(\.wholeNumberValue)
        guard d.count == 14 else { return nil }
        func n(_ r: Range<Int>) -> Int { d[r].reduce(0) { $0 * 10 + $1 } }
        let c = DateComponents(year: n(0..<4), month: n(4..<6), day: n(6..<8), hour: n(8..<10), minute: n(10..<12), second: n(12..<14))
        guard c.year! >= 1990, (1...12).contains(c.month!), (1...31).contains(c.day!), c.hour! < 24, c.minute! < 60, c.second! < 61 else { return nil }
        return Calendar(identifier: .gregorian).date(from: c)
    }

    static func goProModel(_ root: URL) -> String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent("MISC/version.txt"), encoding: .utf8),
              let m = text.firstMatch(of: /"camera type"\s*:\s*"([^"]+)"/) else { return nil }
        let name = String(m.1)
        return name.localizedCaseInsensitiveContains("gopro") ? name : "GoPro " + name
    }

    static func mostCommon(_ values: [String]) -> String? {
        Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +).max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    static func detectDevice(files: [MediaFile], model: String?) -> DeviceKind {
        if files.contains(where: { $0.category == .spherical }) { return .spherical }
        let m = (model ?? "").uppercased()
        let names = files.map { $0.name.uppercased() }
        if m.contains("GOPRO") || m.hasPrefix("HERO") || names.contains(where: { $0.wholeMatch(of: /G[XH][0-9]{6}\.MP4/) != nil })
            || files.contains(where: { $0.relativePath.uppercased().contains("GOPRO/") }) { return .actionCam }
        if m.contains("OSMO") || m.contains("POCKET") || m.contains("ACTION") || m.contains("INSTA360") { return .actionCam }
        // DJI drones and Osmo cameras share their file names. Without a telling model, assume a drone.
        if names.contains(where: { $0.hasPrefix("DJI_") }) { return .drone }
        return files.contains { $0.category != .sidecar } ? .camera : .unknown
    }
}
