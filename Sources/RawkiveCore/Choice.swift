import Foundation

/// The days of a card that a template imports.
public enum DayChoice: String, Codable, CaseIterable, Sendable, Identifiable {
    case all
    /// The newest day with a recording on the card.
    case last
    case today
    public var id: String { rawValue }
}

public extension Profile {
    /// True if this template may leave out recordings of a card.
    var isPartial: Bool { days != .all || onlyProtected }
    /// Files of the camera itself go along, to the main place or to a backup that looks like the card.
    var takesExtras: Bool { wholeCard && (layout == .card || backups.contains { $0.layout == .card && !$0.path.isEmpty }) }
}

public extension MediaGroup {
    /// The day of the recording, for example "2026-12-28". The same as in the names of folders.
    var day: String { PathPlanner.format(date, "yyyy-MM-dd") }
    /// One protected file is enough. RAW and JPG of a picture are never separated.
    var isProtected: Bool { files.contains(where: \.isProtected) }
}

public extension CardContents {
    /// The days with recordings that this template takes, the oldest first.
    func days(_ profile: Profile) -> [(day: String, files: Int)] {
        var found: [String: Int] = [:]
        for g in recordings(profile) where !profile.onlyProtected || g.isProtected { found[g.day, default: 0] += g.files.filter(profile.includes).count }
        return found.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private func recordings(_ p: Profile) -> [MediaGroup] { groups.filter { $0.primaries.contains(where: p.includes) } }

    /// What is imported from this card. Everything else stays on it untouched.
    /// - Parameter picked: days that the user chose for this import instead of those of the template.
    func chosen(_ profile: Profile, days picked: Set<String>? = nil, today: Date = Date()) -> CardContents {
        var c = self
        if picked == nil, !profile.isPartial {
            guard profile.takesExtras else { return c }
            let taken = extras.filter(profile.includes), paths = Set(taken.map(\.relativePath))
            c.unknownFiles.removeAll(where: paths.contains)
            if profile.layout == .card {
                c.groups += taken.map { MediaGroup(key: $0.groupKey, files: [$0], date: $0.modified, camera: model) }
                c.extras = []
            }
            return c
        }
        let wanted: Set<String>?
        if let picked { wanted = picked } else {
            switch profile.days {
            case .all: wanted = nil
            case .last: wanted = Set([recordings(profile).filter { !profile.onlyProtected || $0.isProtected }.map(\.day).max()].compactMap { $0 })
            case .today: wanted = [PathPlanner.format(today, "yyyy-MM-dd")]
            }
        }
        // Files that belong to no recording describe the whole card, so they do not go along.
        c.groups = groups.filter { g in !g.primaries.isEmpty && (wanted?.contains(g.day) ?? true) && (!profile.onlyProtected || g.isProtected) }
        c.extras = []
        return c
    }
}
