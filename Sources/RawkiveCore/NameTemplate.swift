import Foundation

/// What a placeholder in a folder name stands for. In the text it is written as "{project}".
public enum FolderToken: String, CaseIterable, Sendable, Identifiable {
    /// `date` is the day of the import. Year, month and day come from the recording.
    /// `counter` carries its first number, such as "counter:001". The number of digits is kept.
    case project, counter, date, year, month, day, camera
    public var id: String { rawValue }
    /// The placeholder as it is stored in a name.
    public var key: String { self == .counter ? "counter:001" : rawValue }
    public var marker: String { "{\(key)}" }
    public init?(_ key: String) { self.init(rawValue: String(key.prefix { $0 != ":" })) }
    /// The first number of a counter, with leading zeros.
    public static func start(_ key: String) -> String {
        guard let colon = key.firstIndex(of: ":") else { return "001" }
        let digits = String(key[key.index(after: colon)...])
        return digits.isEmpty ? "1" : digits
    }
    public static let names = Set(allCases.map(\.rawValue))
}

/// A name made of free text and placeholders, for example "{project}_{date}".
/// There is always one text before, between and after the placeholders. It may be empty.
public struct NameTemplate: Hashable, Sendable {
    public var texts: [String] = [""]
    public var tokens: [String] = []

    static func isKnown(_ key: String, _ known: Set<String>) -> Bool {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard known.contains(String(parts[0])) else { return false }
        return parts.count == 1 || (parts.count == 2 && parts[0] == "counter" && parts[1].count <= 6 && parts[1].allSatisfy { ("0"..."9").contains($0) })
    }

    /// Braces around anything but the known placeholders are ordinary text.
    public init(_ string: String, known: Set<String>) {
        var rest = Substring(string)
        while let open = rest.firstIndex(of: "{") {
            texts[texts.count - 1] += rest[..<open]
            let after = rest.index(after: open)
            if let close = rest[after...].firstIndex(of: "}"), Self.isKnown(String(rest[after..<close]), known) {
                tokens.append(String(rest[after..<close]))
                texts.append("")
                rest = rest[rest.index(after: close)...]
            } else {
                texts[texts.count - 1] += "{"
                rest = rest[after...]
            }
        }
        texts[texts.count - 1] += rest
    }

    public var string: String { tokens.enumerated().reduce(texts[0]) { $0 + "{\($1.element)}" + texts[$1.offset + 1] } }

    static func isSeparator(_ s: String) -> Bool { s.allSatisfy { " _-.".contains($0) } }
    private static func separated(_ s: String) -> String { s.isEmpty || " _-.".contains(s.last!) ? s : s + "_" }

    /// Puts a placeholder into the text at `slot`, with a separator where one is needed.
    public mutating func insert(_ token: String, at slot: Int) {
        let i = min(max(0, slot), texts.count - 1), t = texts[i]
        let left = i > 0, right = i < tokens.count
        let before = left && t.isEmpty ? "_" : Self.separated(t)
        let after = !right ? "" : left && Self.isSeparator(t) && !t.isEmpty ? t : "_"
        texts[i] = before
        texts.insert(after, at: i + 1)
        tokens.insert(token, at: i)
    }

    public mutating func remove(at i: Int) {
        guard tokens.indices.contains(i) else { return }
        let left = texts[i], right = texts.remove(at: i + 1)
        let first = i == 0, last = i == tokens.count - 1
        tokens.remove(at: i)
        if first, last { texts[i] = Self.isSeparator(left) && Self.isSeparator(right) ? "" : left + right }
        else if first { texts[i] = left + (Self.isSeparator(right) ? "" : right) }
        else if last { texts[i] = (Self.isSeparator(left) ? "" : left) + right }
        else { texts[i] = Self.isSeparator(right) ? left : left + right }
    }

    /// Swaps a placeholder with its neighbour. The text between them stays.
    public mutating func move(at i: Int, by step: Int) {
        guard tokens.indices.contains(i), tokens.indices.contains(i + step) else { return }
        tokens.swapAt(i, i + step)
    }

    /// Fills in the values. A placeholder without a value disappears together with its separator.
    public func render(_ value: (String) -> String?) -> String {
        var name = self
        var values: [String] = []
        for i in tokens.indices.reversed() {
            if let v = value(tokens[i]), !v.isEmpty { values.insert(v, at: 0) } else { name.remove(at: i) }
        }
        return values.enumerated().reduce(name.texts[0]) { $0 + $1.element + name.texts[$1.offset + 1] }
    }
}
