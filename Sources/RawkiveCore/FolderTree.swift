import CryptoKit
import Foundation

/// A folder of a template, with everything inside it.
public struct FolderNode: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    /// Free text with placeholders, see `FolderToken`.
    public var name: String
    /// The files that go into this folder. Extensions win over categories.
    public var categories: Set<MediaCategory> = []
    public var extensions: [String] = []
    /// Takes all files that no other folder asks for. Without such a folder they go into the project folder, or into the main folder if there is no project.
    public var takesRest = false
    public var children: [FolderNode] = []

    public init(name: String, categories: Set<MediaCategory> = [], extensions: [String] = [], takesRest: Bool = false, children: [FolderNode] = []) {
        self.name = name; self.categories = categories; self.extensions = extensions; self.takesRest = takesRest; self.children = children
    }

    public var template: NameTemplate { NameTemplate(name, known: FolderToken.names) }
    public var hasTypes: Bool { !categories.isEmpty || !extensions.isEmpty }
    /// Created with every project, for work that comes later.
    public var staysEmpty: Bool { !hasTypes && !takesRest && children.isEmpty }
    public func contains(_ token: FolderToken) -> Bool { template.tokens.contains { FolderToken($0) == token } }
}

public enum FolderSpot: Equatable, Sendable { case before(UUID), after(UUID), inside(UUID), root }

public extension [FolderNode] {
    /// All folders from top to bottom, with their depth.
    func flat(_ depth: Int = 0) -> [(node: FolderNode, depth: Int)] { flatMap { [($0, depth)] + $0.children.flat(depth + 1) } }

    /// The folders from the top down to the first one that fits.
    func path(_ fits: (FolderNode) -> Bool) -> [FolderNode]? {
        for n in self {
            if fits(n) { return [n] }
            if let below = n.children.path(fits) { return [n] + below }
        }
        return nil
    }
    func find(_ id: UUID) -> FolderNode? { path { $0.id == id }?.last }

    mutating func change(_ id: UUID, _ edit: (inout FolderNode) -> Void) {
        for i in indices { if self[i].id == id { edit(&self[i]) } else { self[i].children.change(id, edit) } }
    }

    /// Takes a folder out together with everything inside it.
    @discardableResult
    mutating func take(_ id: UUID) -> FolderNode? {
        if let i = firstIndex(where: { $0.id == id }) { return remove(at: i) }
        for i in indices { if let n = self[i].children.take(id) { return n } }
        return nil
    }

    /// Removes a folder. The folders inside it move up.
    mutating func dissolve(_ id: UUID) {
        if let i = firstIndex(where: { $0.id == id }) {
            let n = self[i]
            replaceSubrange(i...i, with: n.children)
        } else { for i in indices { self[i].children.dissolve(id) } }
    }

    mutating func put(_ node: FolderNode, _ spot: FolderSpot) {
        switch spot {
        case .root: append(node)
        case .inside(let id): change(id) { $0.children.append(node) }
        case .before(let id), .after(let id):
            if let i = firstIndex(where: { $0.id == id }) { insert(node, at: spot == .before(id) ? i : i + 1) }
            else { for i in indices { self[i].children.put(node, spot) } }
        }
    }

    /// Moves a folder. Not into itself.
    mutating func move(_ id: UUID, _ spot: FolderSpot) {
        switch spot {
        case .before(let t), .after(let t), .inside(let t): guard let n = find(id), n.id != t, n.children.find(t) == nil, find(t) != nil else { return }
        case .root: break
        }
        if let n = take(id) { put(n, spot) }
    }

    /// Puts a new level between a folder and the recordings in it: "Project/RAW" becomes "Project/2026/RAW".
    /// Folders that stay empty keep their place. Nil means the main folder.
    mutating func addLevel(_ node: FolderNode, in id: UUID?) {
        func split(_ all: [FolderNode]) -> ([FolderNode], [FolderNode]) { (all.filter { !$0.isIdle }, all.filter(\.isIdle)) }
        var level = node
        guard let id else {
            let (used, idle) = split(self)
            level.children = used
            level.takesRest = path { $0.takesRest } == nil
            self = [level] + idle
            return
        }
        change(id) { n in
            let (used, idle) = split(n.children)
            level.children = used
            // The files themselves move down as well.
            level.categories = n.categories; level.extensions = n.extensions; level.takesRest = n.takesRest
            n.categories = []; n.extensions = []; n.takesRest = false
            n.children = [level] + idle
        }
    }

    /// Gives a file type to one folder and takes it away from all others.
    mutating func assign(_ category: MediaCategory, to id: UUID) {
        for i in indices {
            if self[i].id == id { self[i].categories.insert(category) } else { self[i].categories.remove(category) }
            self[i].children.assign(category, to: id)
        }
    }
    mutating func assign(extension ext: String, to id: UUID) {
        for i in indices {
            self[i].extensions.removeAll { $0 == ext }
            if self[i].id == id { self[i].extensions.append(ext) }
            self[i].children.assign(extension: ext, to: id)
        }
    }
    mutating func assignRest(to id: UUID?) {
        for i in indices { self[i].takesRest = self[i].id == id; self[i].children.assignRest(to: id) }
    }

    /// The part of the tree that some file types need, as a start for a tree of their own.
    func reduced(to kinds: Set<MediaCategory>) -> [FolderNode] {
        compactMap { n in
            var n = n
            let before = !n.children.isEmpty
            n.id = UUID(); n.extensions = []
            n.categories.formIntersection(kinds)
            n.children = n.children.reduced(to: kinds)
            let keep = n.hasTypes || n.takesRest || !n.children.isEmpty || (before && n.contains(.project))
            return keep ? n : nil
        }
    }

    /// Same folders, even if they were created separately.
    func looksLike(_ other: [FolderNode]) -> Bool {
        count == other.count && zip(self, other).allSatisfy {
            $0.name == $1.name && $0.categories == $1.categories && $0.extensions == $1.extensions && $0.takesRest == $1.takesRest && $0.children.looksLike($1.children)
        }
    }

    private static func fixedID(_ text: String) -> UUID {
        let h = Array<UInt8>(SHA256.hash(data: Data(text.utf8)))
        return UUID(uuid: (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8], h[9], h[10], h[11], h[12], h[13], h[14], h[15]))
    }

    /// Builds the usual structures from a list of levels. The same input always gives the same identifiers.
    static func tree(_ levels: [FolderLevel], projectName: String = "{project}", folders: [TypeFolder]) -> [FolderNode] {
        var levels = levels
        // The project is the outer folder. Older versions could put it below the file types.
        if let p = levels.firstIndex(of: .project), let t = levels.firstIndex(of: .type), p > t { levels.remove(at: p); levels.insert(.project, at: 0) }

        func build(_ levels: ArraySlice<FolderLevel>, _ key: String, _ fill: (inout FolderNode) -> Void) -> [FolderNode] {
            guard let level = levels.first else { return [] }
            let rest = levels.dropFirst()
            var node: FolderNode
            switch level {
            case .project: node = FolderNode(name: projectName)
            case .year: node = FolderNode(name: "{year}")
            case .month: node = FolderNode(name: "{month}")
            case .day: node = FolderNode(name: "{day}")
            case .device: node = FolderNode(name: "{camera}")
            case .type:
                let used = folders.filter { !$0.staysEmpty }.map { f in
                    var n = FolderNode(name: f.name)
                    n.id = f.id
                    let take = { (n: inout FolderNode) in n.categories = f.categories; n.extensions = f.extensions }
                    if rest.isEmpty { take(&n) } else { n.children = build(rest, key + "/" + f.id.uuidString, take) }
                    return n
                }
                let empty = folders.filter(\.staysEmpty).map { f in var n = FolderNode(name: f.name); n.id = f.id; return n }
                return used + empty + (rest.isEmpty ? [] : build(rest, key + "/rest", fill))
            }
            node.id = fixedID(key + "/" + level.rawValue + projectName)
            // Files without a folder for their type go into the last level above it.
            if rest.isEmpty || rest == [.type] { fill(&node) }
            node.children = build(rest, key + "/" + level.rawValue, fill)
            return [node]
        }
        return build(levels[...], folders.first?.id.uuidString ?? "", { $0.takesRest = true })
    }
}

extension FolderNode {
    /// Nothing in this folder ever receives files.
    var isIdle: Bool { !hasTypes && !takesRest && children.allSatisfy(\.isIdle) }
}
