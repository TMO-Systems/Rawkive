import Foundation

/// A report for bug reports. It is made to be posted in public, so it only holds counts, versions and known codes.
/// Never add a name, a path or free text here.
public struct Diagnostics: Sendable {
    public struct Drive: Sendable {
        var format: String, size: Int64, free: Int64, kind: String
        var readOnly: Bool

        /// Nil if nothing is there.
        public init?(_ url: URL) {
            var s = statfs()
            var u = url
            while !FileManager.default.fileExists(atPath: u.path), u.path != "/" { u.deleteLastPathComponent() }
            guard PathPlanner.missingVolume(url) == nil, statfs(u.path, &s) == 0,
                  let v = try? u.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsReadOnlyKey, .volumeIsRemovableKey]) else { return nil }
            format = withUnsafeBytes(of: &s.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            size = Int64(s.f_blocks) * Int64(s.f_bsize); free = Int64(s.f_bavail) * Int64(s.f_bsize)
            kind = v.volumeIsLocal == false ? "network" : v.volumeIsInternal == true ? "internal" : v.volumeIsRemovable == true ? "removable" : "external"
            readOnly = v.volumeIsReadOnly == true
        }
        var text: String { "\(format), \(kind), \(Diagnostics.gigabytes(size)), \(Diagnostics.gigabytes(free)) free" + (readOnly ? ", read-only" : "") }
    }

    public var version = "", build = "", language = ""
    public var settings = AppSettings()
    public var cards: [(contents: CardContents, profile: Profile, drive: Drive?, busy: Bool)] = []
    public var history: [HistoryEntry] = []
    public var templates = 0
    public var configFile = false, updates = false
    public init() {}

    public var text: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        var lines = ["Rawkive \(version) (\(build))", "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(chip), \(language)",
                     "Templates: \(templates), new card: \(settings.insertAction.rawValue), detect device: \(yes(settings.detectProfile)), own extensions: \(settings.customExtensions.count), config file: \(yes(configFile)), updates: \(yes(updates))"]
        if cards.isEmpty { lines += ["", "No card connected"] }
        for (n, c) in cards.enumerated() { lines += [""] + card(n + 1, c.contents, c.profile, c.drive, c.busy) }
        if !history.isEmpty { lines += ["", "Last runs, newest first"] + history.prefix(5).map(run) }
        return lines.joined(separator: "\n")
    }

    private func card(_ n: Int, _ c: CardContents, _ p: Profile, _ drive: Drive?, _ busy: Bool) -> [String] {
        var types: [String: Int] = [:]
        for f in c.files { types[Self.type(f.url), default: 0] += 1 }
        var unknown: [String: Int] = [:]
        for f in c.unknownFiles { unknown[Self.type(URL(fileURLWithPath: f)), default: 0] += 1 }
        var out = ["Card \(n): \(c.device.rawValue)\(busy ? ", busy" : "")", "  Drive: \(drive?.text ?? "not readable")"]
        out.append("  Files: " + list(types) + ", recordings: \(c.groups.count), unreadable: \(c.unreadable.count)")
        if !unknown.isEmpty { out.append("  Unknown files: " + list(unknown)) }
        out.append("  Template: \(p.mode.rawValue), places: \(p.places.count), folders: \(p.folders.flat().count), rename: \(yes(p.renameEnabled)), skip known: \(p.skipKnown ? (p.skipAnywhere ? "anywhere" : "location") : "no"), compare: \(yes(p.verifyCopies)), delete: \(yes(p.deleteAfterCopy)), eject: \(yes(p.ejectAfterCopy))")
        for (name, path) in [("Target", p.basePath), ("Second copy", p.secondPath)] {
            if !path.isEmpty { out.append("  \(name): \(Drive(URL(fileURLWithPath: path))?.text ?? "not connected")") }
            else if name == "Target" { out.append("  Target: none") }
        }
        return out
    }

    private func run(_ e: HistoryEntry) -> String {
        var reasons: [String: Int] = [:]
        for f in e.failures { reasons[Self.reason(f.reason), default: 0] += 1 }
        return "  \(e.kind.rawValue): copied \(e.copied), already there \(e.alreadyThere), deleted \(e.deleted), \(Self.gigabytes(e.bytes))" + (e.cancelled ? ", stopped" : "")
            + (reasons.isEmpty ? "" : ", problems: " + list(reasons))
    }

    private func yes(_ on: Bool) -> String { on ? "yes" : "no" }
    private func list(_ counts: [String: Int]) -> String {
        counts.isEmpty ? "none" : counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(12).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
    static func gigabytes(_ n: Int64) -> String { String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), Double(n) / 1e9) }

    /// Extensions that Rawkive does not know can hold anything, so they stay out.
    static func type(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        return FileTypes.lookup[ext] != nil ? ext : ext.isEmpty ? "without extension" : "other"
    }

    /// Texts from macOS can contain file names. Only known ones are passed on.
    static func reason(_ text: String) -> String {
        if text.hasPrefix(FileFailure.second) { return FileFailure.second + reason(String(text.dropFirst(FileFailure.second.count))) }
        if ["could not be read", "nicht lesbar"].contains(text) { return "could not be read" }
        return known.contains(text) ? text : "other"
    }
    private static let known: Set<String> = Set((1...106).map { String(cString: strerror($0)) })
        .union(["changed while reading", "checksum mismatch", "not on the card", "changed on the card", "copy changed or missing", "same file", "copy is on the same volume"])
}
