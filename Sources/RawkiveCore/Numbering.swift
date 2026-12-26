import Foundation

/// The folders inside other folders, read once. Shared by all plans for one card.
public final class FolderListing: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [String: [String]] = [:]
    public init() {}

    func folders(in parent: URL) -> [String] {
        if let known = lock.withLock({ cache[parent.path] }) { return known }
        let all = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        let names = all.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(\.lastPathComponent)
        lock.withLock { cache[parent.path] = names }
        return names
    }
}

/// Continues numbered folders such as "001_Name". One plan gives the same folder the same number every time.
final class Numbering: @unchecked Sendable {
    let listing: FolderListing
    private let lock = NSLock()
    private var given: [String: String] = [:]
    private var highest: [String: Int] = [:]
    init(_ listing: FolderListing) { self.listing = listing }

    /// Stand-ins for values while a name is turned into a search pattern.
    private static func mark(_ i: Int) -> String { String(UnicodeScalar(0xE000 + UInt32(i))!) }

    /// Matches names built like the template. The number is the group "count".
    private static func pattern(_ name: NameTemplate, _ value: (String) -> String?) -> NSRegularExpression? {
        var parts: [String] = [], counted = false, seen: [String: Int] = [:]
        let text = name.render { key in
            let part: String
            switch FolderToken(key) {
            // Names that start with a date are not numbers.
            case .counter: part = counted ? "[0-9]+" : "(?![0-9]{4}-[0-9]{2})(?<count>[0-9]{1,6})(?![0-9])"; counted = true
            case nil: return nil
            default:
                guard let v = value(key) else { return nil }
                // The same placeholder has the same value. Searching for it anew each time could take forever.
                if let n = seen[key] { part = "\\k<v\(n)>" } else { seen[key] = parts.count; part = "(?<v\(parts.count)>\(v))" }
            }
            parts.append(part)
            return mark(parts.count - 1)
        }
        guard var s = PathPlanner.clean(text).map(NSRegularExpression.escapedPattern) else { return nil }
        for (i, p) in parts.enumerated() { s = s.replacingOccurrences(of: mark(i), with: p) }
        return try? NSRegularExpression(pattern: "^" + s + "$", options: .caseInsensitive)
    }

    private static func number(_ name: String, _ r: NSRegularExpression?) -> String? {
        guard let m = r?.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)), let g = Range(m.range(withName: "count"), in: name) else { return nil }
        return String(name[g])
    }

    /// The finished folder name. `value` gives everything except the number.
    func name(_ template: NameTemplate, in parent: URL?, _ value: (String) -> String?) -> String? {
        let counter = template.tokens.first { FolderToken($0) == .counter }, start = counter.map(FolderToken.start) ?? ""
        func build(_ n: String) -> String? { PathPlanner.clean(template.render { FolderToken($0) == .counter ? n : value($0) }) }
        guard counter != nil, let parent else { return build(start) }
        let key = parent.path.lowercased() + "\n" + template.string, own = key + "\n" + (build("") ?? "")
        return lock.withLock {
            if let old = given[own] { return old }
            let all = listing.folders(in: parent)
            // The same project again continues in its folder. A name without any value starts a new one each time.
            if template.tokens.contains(where: { FolderToken($0) != .counter && value($0)?.isEmpty == false }) {
                let same = Self.pattern(template) { value($0).map(NSRegularExpression.escapedPattern) }
                if let old = all.filter({ Self.number($0, same) != nil }).max(by: { Int(Self.number($0, same)!)! < Int(Self.number($1, same)!)! }) { given[own] = old; return old }
            }
            func any(_ key: String) -> String? {
                switch FolderToken(key) {
                case .year: "\\d{4}"
                case .month: "\\d{4}-\\d{2}"
                case .day, .date: "\\d{4}-\\d{2}-\\d{2}"
                default: ".*?"
                }
            }
            // Folders without a project name count as well.
            let styles = [Self.pattern(template, any), Self.pattern(template) { FolderToken($0) == .project ? nil : any($0) }]
            let numbers = all.compactMap { n in styles.lazy.compactMap { Self.number(n, $0) }.first }
            let top = numbers.max { Int($0)! < Int($1)! }
            let last = max(top.flatMap { Int($0) } ?? -1, highest[key] ?? -1)
            let next = max(last + 1, Int(start) ?? 1)
            let width = max(start.count, top?.count ?? 0)
            highest[key] = next
            let digits = String(next)
            let result = build(String(repeating: "0", count: max(0, width - digits.count)) + digits)
            given[own] = result
            return result
        }
    }
}
