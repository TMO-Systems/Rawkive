import Foundation

public struct PlannedFile: Sendable {
    public let file: MediaFile
    public let folder: URL
    public let stem: String
    public func url(suffix: Int) -> URL {
        let name = suffix < 2 ? stem : "\(stem)_\(suffix)"
        let ext = file.url.pathExtension
        return folder.appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)")
    }
}

public struct PlannedGroup: Sendable {
    public let group: MediaGroup
    public let files: [PlannedFile]
}

public enum PlanError: Error, Equatable { case noDestination(MediaCategory), destinationOnCard }

public struct PathPlanner: Sendable {
    public var profile: Profile
    public var project: String
    public var device: DeviceKind
    public var cardID: String
    public var fallbackDeviceName: String

    public init(profile: Profile, project: String, device: DeviceKind, cardID: String, fallbackDeviceName: String) {
        self.profile = profile; self.project = project; self.device = device
        self.cardID = cardID; self.fallbackDeviceName = fallbackDeviceName
    }

    public func plan(_ contents: CardContents) throws -> [PlannedGroup] {
        let card = contents.root.canonical.path
        var result: [PlannedGroup] = []
        var number = 0
        for group in contents.groups {
            let files = group.files.filter(profile.includes)
            guard let lead = group.lead, !files.isEmpty else { continue }
            number += 1
            var planned: [PlannedFile] = []
            for file in files {
                // Sidecar files stay next to the recording they belong to.
                let guide = file.category == .sidecar ? lead : file
                guard let root = profile.root(for: guide.category, device: device, cardID: cardID) else {
                    throw PlanError.noDestination(guide.category)
                }
                let folder = levels(for: guide, own: file, group: group).reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
                let target = folder.canonical.path
                if target == card || target.hasPrefix(card + "/") { throw PlanError.destinationOnCard }
                planned.append(PlannedFile(file: file, folder: folder, stem: stem(for: file, group: group, number: number)))
            }
            // If renaming would give two parts the same name, this group keeps its original names.
            if Set(planned.map { $0.url(suffix: 0).path.lowercased() }).count < planned.count {
                planned = planned.map { PlannedFile(file: $0.file, folder: $0.folder, stem: $0.file.stem) }
            }
            result.append(PlannedGroup(group: group, files: planned))
        }
        return result
    }

    func levels(for guide: MediaFile, own: MediaFile, group: MediaGroup) -> [String] {
        profile.levels.compactMap { level in
            switch level {
            case .project: return Self.clean(project)
            case .year: return Self.format(group.date, "yyyy")
            case .month: return Self.format(group.date, "yyyy-MM")
            case .day: return Self.format(group.date, "yyyy-MM-dd")
            case .device: return Self.clean(group.camera ?? fallbackDeviceName)
            case .type:
                // An extension rule may still send a sidecar somewhere else on purpose.
                let match = profile.typeFolders.first { $0.extensions.contains(own.ext) }
                    ?? profile.typeFolders.first { $0.extensions.contains(guide.ext) }
                    ?? profile.typeFolders.first { $0.categories.contains(guide.category) }
                return match.flatMap { Self.clean($0.name) }
            }
        }
    }

    func stem(for file: MediaFile, group: MediaGroup, number: Int) -> String {
        // Insta360 and DJI software finds the parts of a 360° recording by their original names.
        guard profile.renameEnabled, !group.isSpherical, let lead = group.lead else { return file.stem }
        var name = profile.renamePattern
        let values = [
            "{date}": Self.format(group.date, "yyyy-MM-dd"), "{time}": Self.format(group.date, "HHmmss"),
            "{camera}": group.camera ?? fallbackDeviceName, "{project}": project,
            "{name}": lead.stem, "{number}": String(format: "%04d", number),
        ]
        for (token, value) in values { name = name.replacingOccurrences(of: token, with: value) }
        guard var base = Self.clean(name) else { return file.stem }
        // Sony's C0001M01.XML keeps its "M01" so it stays distinct from the clip.
        if file.stem.count > lead.stem.count, file.stem.hasPrefix(lead.stem) { base += file.stem.dropFirst(lead.stem.count) }
        return base
    }

    /// Turns typed text into one safe folder or file name. Nil if nothing is left.
    public static func clean(_ text: String) -> String? {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var s = text.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") || s.hasSuffix(" ") { s.removeLast() }
        while s.utf8.count > 180 { s.removeLast() }
        return s.isEmpty ? nil : s
    }

    static func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
