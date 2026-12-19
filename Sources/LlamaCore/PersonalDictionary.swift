import Foundation

public struct Spelling: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let preferred: String
    public let variants: [String]

    public init(_ preferred: String, variants: [String] = [], id: UUID = UUID()) {
        self.id = id
        self.preferred = Self.clean(preferred)
        var seen = Set([self.preferred.lowercased()])
        self.variants = variants.map(Self.clean).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    public static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public var forms: [String] { [preferred] + variants }
    public var keys: Set<String> { Set(forms.map { $0.lowercased() }) }
}

/// Walk the original text once. Prefer the longest whole phrase at each
/// position, and never feed a replacement back into another rule.
public struct PersonalDictionary: Sendable {
    private struct Node: Sendable {
        var next: [String: Int] = [:]
        var replacement: String?
    }
    private var nodes = [Node()]

    public init(_ entries: [Spelling]) {
        for entry in entries where !entry.preferred.isEmpty {
            for form in entry.forms {
                var i = 0
                for c in form {
                    let key = c.lowercased()
                    if let next = nodes[i].next[key] { i = next }
                    else {
                        nodes[i].next[key] = nodes.count
                        i = nodes.count
                        nodes.append(Node())
                    }
                }
                nodes[i].replacement = entry.preferred
            }
        }
    }

    public func correct(_ text: String) -> String {
        guard nodes.count > 1 else { return text }
        let chars = Array(text)
        func word(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        var result = "", i = 0
        while i < chars.count {
            var j = i, node = 0
            var best: (Int, String)?
            if i == 0 || !word(chars[i-1]) || !word(chars[i]) {
                while j < chars.count {
                    let space = chars[j].isWhitespace
                    guard let next = nodes[node].next[space ? " " : chars[j].lowercased()] else { break }
                    node = next
                    j += 1
                    if space { while j < chars.count && chars[j].isWhitespace { j += 1 } }
                    if let value = nodes[node].replacement,
                       j == chars.count || !word(chars[j]) || !word(chars[j-1]) {
                        best = (j, value)
                    }
                }
            }
            if let (end, value) = best { result += value; i = end }
            else { result.append(chars[i]); i += 1 }
        }
        return result
    }

    public func apply(to passages: inout [Passage]) {
        guard nodes.count > 1 else { return }
        for index in passages.indices {
            passages[index].text = correct(passages[index].text)
        }
    }

    public func apply(to doc: inout Document, parts: Set<UUID> = []) -> Int {
        var changed = 0
        for i in doc.chapters.indices {
            let chapter = doc.chapters[i]
            guard !chapter.busy, parts.isEmpty || parts.contains(chapter.id),
                  var copy = chapter.revision else { continue }
            apply(to: &copy.passages)
            guard copy != chapter.revision else { continue }
            copy.id = UUID()
            copy.created = Date()
            doc.chapters[i].revisions.append(copy)
            doc.chapters[i].current = chapter.revisions.count
            changed += 1
        }
        return changed
    }
}
