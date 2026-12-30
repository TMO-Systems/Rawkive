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
    /// Drives without a readable list of files, and why.
    public enum Unread: String, Sendable { case reading = "still being read", failed = "could not be read", notACard = "not recognized as a card" }
    public var unread: [(state: Unread, drive: Drive?)] = []
    /// Connected drives that cannot be ejected. Rawkive never treats them as cards.
    public var fixedDrives = 0
    /// Why the last import of each card did not start, see `code`.
    public var blocked: [String] = []
    public enum Home: String, Sendable { case applications = "Applications", other = "another folder", temporary = "temporary place, move it to Applications" }
    public var home = Home.other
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
        var lines = ["Rawkive \(version) (\(build))", "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(chip), \(language), UTC\(Self.offset())", "Installed in: \(home.rawValue)",
                     "Templates: \(templates), new card: \(settings.insertAction.rawValue), detect device: \(yes(settings.detectProfile)), own extensions: \(settings.customExtensions.count), config file: \(yes(configFile)), updates: \(yes(updates))"]
        if cards.isEmpty, unread.isEmpty { lines += ["", "No card connected"] }
        for (n, c) in cards.enumerated() { lines += [""] + card(n + 1, c.contents, c.profile, c.drive, c.busy) }
        if !unread.isEmpty { lines += [""] + unread.map { "Drive \($0.state.rawValue): \($0.drive?.text ?? "no details")" } }
        if fixedDrives > 0 { lines += ["", "Drives that cannot be ejected: \(fixedDrives)"] }
        if !blocked.isEmpty { lines += ["", "Import not possible: " + blocked.joined(separator: ", ")] }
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
        if !c.ignored.isEmpty { out.append("  Files of the camera, not copied: " + list(c.ignored)) }
        if !c.groups.isEmpty { out.append("  Dates: " + dates(c.groups)) }
        out.append("  Selection: days \(p.days.rawValue), only protected: \(yes(p.onlyProtected)), delete protected: \(yes(p.deleteProtected)), warn: \(yes(p.warnProtected)), protected on the card: \(c.groups.filter(\.isProtected).count), main place like the \(p.layout.rawValue), folder per card: \(yes(p.cardFolder)), files of the camera: \(yes(p.wholeCard))")
        out.append("  Template: \(p.mode.rawValue), places: \(p.places.count), folders: \(p.folders.flat().count) with \(tokens(p)), rename: \(yes(p.renameEnabled)), skip known: \(p.skipKnown ? (p.skipAnywhere ? "anywhere" : "location") : "no"), compare: \(yes(p.verifyCopies)), backups: \(p.backups.count)\(p.backups.isEmpty ? "" : ", order: " + p.backupOrder.rawValue), delete: \(yes(p.deleteAfterCopy))\(p.deleteAfterCopy && p.deleteInCloud ? ", also with copies in the cloud" : ""), eject: \(yes(p.ejectAfterCopy))")
        for (name, path) in [("Target", p.basePath)] + p.backups.enumerated().map({ ("Backup \($0.offset + 1), like the \($0.element.layout.rawValue)", $0.element.path) }) {
            if !path.isEmpty { out.append("  \(name): \(Drive(URL(fileURLWithPath: path))?.text ?? "not connected")") }
            else if name == "Target" { out.append("  Target: none") }
        }
        return out
    }

    /// Only years, so the report does not say when somebody was on a job.
    private func dates(_ groups: [MediaGroup]) -> String {
        let calendar = Calendar(identifier: .gregorian), years = groups.map { calendar.component(.year, from: $0.date) }
        let days = Set(groups.map { calendar.startOfDay(for: $0.date) }).count, future = groups.filter { $0.date > Date(timeIntervalSinceNow: 86400) }.count
        var sources: [String: Int] = [:]
        for g in groups { sources[g.dateSource.rawValue, default: 0] += 1 }
        return "\(days) days, years \(years.min()!) to \(years.max()!), in the future \(future), from: " + list(sources)
    }

    /// The placeholders of the folders from top to bottom. Never the text around them.
    private func tokens(_ p: Profile) -> String {
        var seen: [String] = []
        for t in p.folders.flat().flatMap(\.node.template.tokens).compactMap({ FolderToken($0) }) where !seen.contains(t.rawValue) { seen.append(t.rawValue) }
        return seen.isEmpty ? "fixed names" : seen.joined(separator: " + ")
    }

    private static func offset(_ zone: TimeZone = .current) -> String {
        let m = zone.secondsFromGMT() / 60
        return String(format: "%+d", m / 60) + (m % 60 == 0 ? "" : String(format: ":%02d", abs(m % 60)))
    }

    /// A fixed word for an error, without the names in it.
    public static func code(_ error: Error) -> String {
        switch error {
        case PlanError.noDestination: "no folder chosen"
        case PlanError.notConnected: "drive not connected"
        case PlanError.backupNotConnected: "backup drive not connected"
        case PlanError.backupOverlaps: "backup inside another location"
        case PlanError.protected: "folder of the system"
        case PlanError.destinationOnCard: "location is on the card"
        case is NotEnoughSpace: "not enough space"
        default: reason(describe(error))
        }
    }

    private func run(_ e: HistoryEntry) -> String {
        var reasons: [String: Int] = [:]
        for f in e.failures { reasons[Self.reason(f.reason), default: 0] += 1 }
        let days = max(0, Int(Date().timeIntervalSince(e.date) / 86400))
        let speed = e.seconds.flatMap { $0 >= 1 ? " in \(Int($0)) s (\(Int(Double(e.bytes) / 1e6 / $0)) MB/s)" : nil } ?? ""
        return "  \(days == 0 ? "today" : "\(days) days ago"), \(e.kind.rawValue): copied \(e.copied), already there \(e.alreadyThere), deleted \(e.deleted), \(Self.gigabytes(e.bytes))\(speed)" + (e.cancelled ? ", stopped" : "")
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
        return FileTypes.lookup[ext] != nil || others.contains(ext) ? ext : ext.isEmpty ? "without extension" : "other"
    }

    /// Public file types that Rawkive does not support. Seeing them here shows what is missing.
    private static let others: Set<String> = ["cine", "arq", "heics", "dcr", "kdc", "mef", "mos", "cap", "eip", "rwz", "bay", "webp", "jxl", "bmp", "gif",
                                              "webm", "vob", "mod", "tod", "dv", "ts", "mxl", "dpx", "exr", "gcsv", "bbl", "bfl", "fit", "ogg", "opus", "caf", "w64", "rf64", "bwf", "zip", "pdf"]

    /// Texts from macOS can contain file names. Only known ones are passed on.
    static func reason(_ text: String) -> String {
        // Before 0.21 there was one second copy.
        for prefix in [FileFailure.backup, FileFailure.reading, "second copy: "] where text.hasPrefix(prefix) { return prefix + reason(String(text.dropFirst(prefix.count))) }
        if ["could not be read", "nicht lesbar"].contains(text) { return "could not be read" }
        return known.contains(text) ? text : "other"
    }
    private static let known: Set<String> = Set((1...106).map { String(cString: strerror($0)) })
        .union(["changed while reading", "checksum mismatch", "not on the card", "changed on the card", "copy changed or missing", "same file", "copy is on the same volume"])
}
