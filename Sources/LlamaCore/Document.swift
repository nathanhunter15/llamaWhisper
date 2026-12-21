import Foundation

public enum LibraryKind: String, Codable, CaseIterable, Sendable {
    case recording, dictation
    public var label: String { self == .recording ? "Recordings" : "Dictations" }
}

public enum CaptureSource: String, Codable, Sendable, CaseIterable, Identifiable {
    case mic, system, both
    public var id: Self { self }
    public var label: String {
        switch self {
        case .mic: return "Microphone"
        case .system: return "Mac audio"
        case .both: return "Mic + Mac audio"
        }
    }
    public var icon: String {
        switch self {
        case .mic: return "mic"
        case .system: return "speaker.wave.2"
        case .both: return "person.wave.2"
        }
    }
}

public struct Passage: Identifiable, Codable, Sendable, Equatable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var speaker: String?
    public var text: String
    public init(_ text: String, start: Double, end: Double, speaker: String? = nil) {
        self.text = text; self.start = start; self.end = end; self.speaker = speaker
    }
}

public struct Revision: Identifiable, Codable, Sendable, Equatable {
    public var id = UUID()
    public var created = Date()
    public var model: SpeechModel
    public var passages: [Passage]
    public var note: String?
    public var text: String { passages.map(\.text).joined(separator: "\n") }
    public init(model: SpeechModel, passages: [Passage], note: String? = nil) {
        self.model = model; self.passages = passages; self.note = note
    }
}

public struct Chapter: Identifiable, Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case recording, importing, queued, working, ready, failed
    }
    public var id = UUID()
    public var title = ""
    public var duration: Double = 0
    public var peaks: [Float] = []
    public var model: SpeechModel
    public var separate: Bool
    public var speakerCount: Int?
    public var state: State
    public var error: String?
    public var revisions: [Revision] = []
    public var current = 0
    public var revision: Revision? { revisions.indices.contains(current) ? revisions[current] : nil }
    public var busy: Bool { [.recording, .importing, .queued, .working].contains(state) }
    public init(model: SpeechModel, separate: Bool, state: State = .recording) {
        self.model = model; self.separate = separate; self.state = state
    }
    public mutating func finish(_ revision: Revision) {
        revisions.append(revision); current = revisions.count - 1
        state = .ready; error = nil
    }
}

public struct Voice: Identifiable, Sendable, Codable, Equatable {
    public var id = UUID()
    public var name: String
    public var vector: [Float]
    public var samples: Int
    public init(name: String, vector: [Float]) {
        self.name = name; self.vector = vector; self.samples = 1
    }
    public mutating func learn(_ example: [Float]) {
        guard vector.count == example.count, !vector.isEmpty else { return }
        let weight = Float(min(samples, 8))
        vector = Voice.unit(zip(Voice.unit(vector), Voice.unit(example)).map { $0 * weight + $1 })
        samples += 1
    }
    static func unit(_ v: [Float]) -> [Float] {
        let length = sqrt(v.reduce(0) { $0 + $1 * $1 })
        return length > 0 ? v.map { $0 / length } : v
    }
    public static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return zip(unit(a), unit(b)).reduce(Float(0)) { $0 + $1.0 * $1.1 }
    }
}

public struct Participant: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var label: String
    public var vector: [Float]
    public var named = false
    public var profileID: UUID?
    /// A hint from repeated speech, separate from a user-confirmed identity.
    public var suggestedProfileID: UUID?
    public init(id: String = UUID().uuidString, label: String, vector: [Float] = []) {
        self.id = id; self.label = label; self.vector = vector
    }
    public func suggestion(in voices: [Voice]) -> Voice? {
        guard !named, !vector.isEmpty else { return nil }
        let ranked = voices.map { ($0, Voice.similarity($0.vector, vector)) }.sorted { $0.1 > $1.1 }
        guard let best = ranked.first else { return nil }
        let lead = ranked.count < 2 ? Float.infinity : best.1 - ranked[1].1
        if best.0.id == suggestedProfileID, best.1 >= 0.45, lead >= 0.20 { return best.0 }
        return best.1 >= 0.52 && lead > 0.06 ? best.0 : nil
    }
}

public struct Document: Identifiable, Codable, Sendable, Equatable {
    public var id = UUID()
    public var title: String
    public var created = Date()
    public var kind: LibraryKind
    public var source: CaptureSource?
    public var microphoneName: String?
    public var dictationTiming: DictationTiming?
    public var chapters: [Chapter] = []
    public var participants: [Participant] = []
    public var duration: Double { chapters.reduce(0) { $0 + $1.duration } }
    public var text: String { chapters.compactMap { $0.revision?.text }.joined(separator: "\n\n") }
    public var busy: Bool { chapters.contains { $0.busy } }
    public var displayName: String {
        if kind == .dictation, !text.isEmpty { return String(text.prefix(120)).replacingOccurrences(of: "\n", with: " ") }
        if !title.isEmpty { return title }
        if let first = chapters.first?.revision?.passages.first?.text, !first.isEmpty {
            return first.split(whereSeparator: { $0.isWhitespace }).prefix(7).joined(separator: " ")
        }
        return "Recording"
    }
    public init(title: String, kind: LibraryKind, source: CaptureSource? = nil) {
        self.title = title; self.kind = kind; self.source = source
    }
    public func participant(_ id: String?) -> Participant? { participants.first { $0.id == id } }
    public func offset(of id: UUID) -> Double { chapters.prefix { $0.id != id }.reduce(0) { $0 + $1.duration } }
    public func contains(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || text.localizedStandardContains(query)
        || chapters.contains { $0.title.localizedStandardContains(query) }
        || participants.contains { $0.label.localizedStandardContains(query) }
    }
    public mutating func mergeSpeaker(_ id: String, into destination: String) {
        guard id != destination, participant(destination) != nil else { return }
        for i in chapters.indices {
            for j in chapters[i].revisions.indices {
                for k in chapters[i].revisions[j].passages.indices where chapters[i].revisions[j].passages[k].speaker == id {
                    chapters[i].revisions[j].passages[k].speaker = destination
                }
            }
        }
        participants.removeAll { $0.id == id }
    }
    /// Resolve clip-local clusters at commit time, so edits made during inference survive.
    public mutating func integrate(_ result: SpeechOutput, chapterID: UUID) {
        guard let index = chapters.firstIndex(where: { $0.id == chapterID }) else { return }
        var translation: [String: String] = [:]
        var reserved = Set<String>()
        var lines = result.revision.passages
        for line in lines {
            guard let key = line.speaker, translation[key] == nil else { continue }
            let v = result.embeddings[key] ?? []
            let profile = result.matchedVoices[key]
            let available = participants.filter { !reserved.contains($0.id) }
            let candidates = available.filter { profile == nil || $0.profileID == nil || $0.profileID == profile }
                .map { ($0.id, Voice.similarity(v, $0.vector)) }.sorted { $0.1 > $1.1 }
            let matched: String
            if let profile, let known = available.first(where: { $0.profileID == profile }) {
                matched = known.id
            } else if let best = candidates.first, best.1 >= 0.50,
               candidates.count == 1 || best.1 - candidates[1].1 > 0.05 {
                matched = best.0
                // A new pass may have split a previously mixed speaker. Keep
                // the clean sample for suggestions without training People.
                if profile != nil, let i = participants.firstIndex(where: { $0.id == matched && !$0.named }) {
                    participants[i].vector = v
                }
            } else {
                var number = 1
                while participants.contains(where: { $0.label == "Speaker \(number)" }) { number += 1 }
                let person = Participant(label: "Speaker \(number)", vector: v)
                participants.append(person)
                matched = person.id
            }
            if let profile, let i = participants.firstIndex(where: { $0.id == matched && !$0.named }) {
                participants[i].suggestedProfileID = profile
            }
            translation[key] = matched
            reserved.insert(matched)
        }
        for i in lines.indices { lines[i].speaker = lines[i].speaker.flatMap { translation[$0] } }
        var revision = result.revision
        revision.passages = lines
        chapters[index].finish(revision)
        if index == 0 && kind == .recording && title.isEmpty && !revision.text.isEmpty {
            title = String(displayName.prefix(80))
        }
    }
}

public struct SpeechOutput: Sendable {
    public var revision: Revision
    public var embeddings: [String: [Float]]
    public var matchedVoices: [String: UUID]
    public init(_ revision: Revision, embeddings: [String: [Float]] = [:], matchedVoices: [String: UUID] = [:]) {
        self.revision = revision; self.embeddings = embeddings; self.matchedVoices = matchedVoices
    }
}

public func clockText(_ seconds: Double) -> String {
    let value = seconds.isFinite ? Int(min(1e10, max(0, seconds))) : 0
    if value < 3600 { return String(format: "%02d:%02d", value / 60, value % 60) }
    return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
}

public enum ExportFormat: String, CaseIterable, Sendable {
    case txt, md, srt, vtt
    public var label: String {
        switch self {
        case .txt: return "Plain text"
        case .md: return "Markdown"
        case .srt: return "SubRip (.srt)"
        case .vtt: return "WebVTT (.vtt)"
        }
    }
    static func timestamp(_ v: Double, comma: Bool) -> String {
        let t = Int((max(v, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", t / 3600000, t / 60000 % 60, t / 1000 % 60, comma ? "," : ".", t % 1000)
    }
}

extension Document {
    public func rendered(_ format: ExportFormat = .txt, selection: Set<UUID> = [], names: Bool = true,
                         timestamps: Bool = false, headings: Bool = false) -> String {
        let subtitles = format == .srt || format == .vtt
        var parts: [String] = []
        var offset = 0.0
        var cue = 0
        if format == .vtt { parts.append("WEBVTT") }
        if format == .md { parts.append("# " + displayName) }
        for (i, chapter) in chapters.enumerated() where selection.isEmpty || selection.contains(chapter.id) {
            defer { offset += chapter.duration }
            guard let revision = chapter.revision else { continue }
            var rows: [String] = []
            if (headings || format == .md) && !subtitles && (chapters.count > 1 || !chapter.title.isEmpty) {
                let label = chapter.title.isEmpty ? "Part \(i + 1)" : chapter.title
                rows.append((format == .md ? "## " : "") + label)
            }
            for p in revision.passages {
                let text = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let label = names ? participant(p.speaker)?.label : nil
                let prefix = label.map { format == .md ? "**\($0)**  " : "\($0): " } ?? ""
                if subtitles {
                    cue += 1
                    let a = ExportFormat.timestamp(offset + p.start, comma: format == .srt)
                    let b = ExportFormat.timestamp(offset + max(p.end, p.start + 0.01), comma: format == .srt)
                    let body = (prefix + text).components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: "\n")
                    rows.append("\(cue)\n\(a) --> \(b)\n\(body)")
                } else {
                    let stamp = timestamps ? "[\(clockText(self.offset(of: chapter.id) + p.start))] " : ""
                    rows.append(stamp + prefix + text)
                }
            }
            if !rows.isEmpty { parts.append(rows.joined(separator: subtitles || format == .md ? "\n\n" : "\n")) }
        }
        return parts.joined(separator: "\n\n")
    }
}
