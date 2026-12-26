import Foundation

/// Software that a finished project is handed over to.
public enum Editor: String, Codable, CaseIterable, Sendable, Identifiable {
    case resolve, lightroom
    public var id: String { rawValue }

    public var bundleIDs: [String] {
        switch self {
        case .resolve: ["com.blackmagic-design.DaVinciResolve", "com.blackmagic-design.DaVinciResolveLite"]
        case .lightroom: ["com.adobe.LightroomClassicCC7"]
        }
    }
}

/// The photos and videos of a project for the Lightroom catalog, sorted like the folders on the drive.
/// Built from the drive, so recordings of all earlier cards are included.
public struct HandOff: Sendable {
    public struct Item: Hashable, Sendable {
        public let url: URL
        public let category: MediaCategory
        /// The folders below the project.
        public let folders: [String]
    }

    public let name: String
    public let items: [Item]

    /// - Parameter homes: the project folders. Several if file types go to different places.
    public init(name: String, homes: [URL], custom: [String: MediaCategory] = [:]) {
        self.name = name
        var items: [Item] = []
        for home in homes {
            let base = home.standardizedFileURL.pathComponents
            let all = FileManager.default.enumerator(at: home, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            for case let url as URL in all ?? .init() {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let folders = Array(url.standardizedFileURL.pathComponents.dropFirst(base.count).dropLast())
                guard let c = FileTypes.category(name: url.lastPathComponent, parents: folders, custom: custom), [.photo, .raw, .video].contains(c) else { continue }
                items.append(Item(url: url, category: c, folders: folders))
            }
        }
        self.items = items.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
    }

    // MARK: Lightroom Classic

    /// The job for the plug-in: the project's name, then one line per photo with its collection and path.
    /// Other spellings of an umlaut or accent follow, because the catalog may hold another one than the drive.
    public func lightroomJob() -> String {
        let lines = items.filter { !$0.url.path.contains(where: \.isNewline) && !$0.url.path.contains("\t") }.map { item in
            let folder = item.folders.joined(separator: " › ")
            var paths = [item.url.path]
            // Swift takes both spellings for equal, so compare the bytes.
            for p in [item.url.path.precomposedStringWithCanonicalMapping, item.url.path.decomposedStringWithCanonicalMapping]
            where !paths.contains(where: { $0.utf8.elementsEqual(p.utf8) }) { paths.append(p) }
            return ([folder.isEmpty ? name : folder] + paths).joined(separator: "\t")
        }
        return ([name.replacingOccurrences(of: "\n", with: " ")] + lines).joined(separator: "\n") + "\n"
    }
}
