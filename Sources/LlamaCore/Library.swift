import Foundation

/// One atomic manifest per recording. Media names are derived from UUIDs, never user text.
public struct Library: Sendable {
    public let root: URL
    public init(root: URL = ModelStore.home) {
        self.root = root
    }
    public var recordings: URL { root.appendingPathComponent("Library", isDirectory: true) }
    public var voiceFile: URL { root.appendingPathComponent("Voices.json") }
    public func directory(_ id: UUID) -> URL { recordings.appendingPathComponent(id.uuidString, isDirectory: true) }
    public func audio(_ document: UUID, _ chapter: UUID, track: CaptureSource? = nil) -> URL {
        let suffix = track.map { ".\($0.rawValue)" } ?? ""
        return directory(document).appendingPathComponent(chapter.uuidString + suffix + ".wav")
    }
    public func save(_ document: Document, beforeCapture: Bool = false) throws {
        let dir = directory(document.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let dest = dir.appendingPathComponent("Recording.json")
        try JSONEncoder().encode(document).write(to: dest, options: .atomic)
        if beforeCapture {
            let journal = try FileHandle(forWritingTo: dest)
            defer { try? journal.close() }
            try journal.synchronize()
        }
    }
    public func saveVoices(_ voices: [Voice]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(voices).write(to: voiceFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: voiceFile.path)
    }
    public func loadVoices() throws -> [Voice] {
        guard FileManager.default.fileExists(atPath: voiceFile.path) else { return [] }
        return try JSONDecoder().decode([Voice].self, from: Data(contentsOf: voiceFile))
    }
    public func trash(_ document: UUID) throws {
        try FileManager.default.trashItem(at: directory(document), resultingItemURL: nil)
    }
    public func finalise(_ id: UUID, _ chapter: UUID, source: CaptureSource?, repair: Bool = false) throws -> AudioSummary {
        let file = audio(id, chapter)
        if source == .both && !FileManager.default.fileExists(atPath: file.path) {
            let mic = audio(id, chapter, track: .mic), system = audio(id, chapter, track: .system)
            if repair { try WaveWriter.repair(mic); try WaveWriter.repair(system) }
            try AudioFiles.mix(mic: mic, system: system, to: file)
        }
        if repair { try WaveWriter.repair(file) }
        return try AudioFiles.summary(file)
    }
    public func load() throws -> (documents: [Document], unreadable: [URL]) {
        let fm = FileManager.default
        try fm.createDirectory(at: recordings, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let urls = try fm.contentsOfDirectory(at: recordings, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        var documents: [Document] = []
        var unreadable: [URL] = []
        for url in urls {
            guard let id = UUID(uuidString: url.lastPathComponent) else { continue }
            do {
                let blob = try Data(contentsOf: url.appendingPathComponent("Recording.json"))
                var doc = try JSONDecoder().decode(Document.self, from: blob)
                guard doc.id == id else { throw AppError("This recording has moved.") }
                var changed = false
                for i in doc.chapters.indices where doc.chapters[i].busy {
                    changed = true
                    do {
                        if doc.chapters[i].state == .importing {
                            doc.chapters[i].state = .failed
                            doc.chapters[i].error = "Import stopped early. Drop the original file here again."
                            continue
                        }
                        let details = try finalise(id, doc.chapters[i].id, source: doc.source, repair: true)
                        doc.chapters[i].duration = details.duration
                        doc.chapters[i].peaks = details.peaks
                        doc.chapters[i].state = .queued
                        doc.chapters[i].error = nil
                    } catch {
                        doc.chapters[i].state = .failed
                        doc.chapters[i].error = error.localizedDescription
                    }
                }
                if changed { try save(doc) }
                documents.append(doc)
            } catch { unreadable.append(url) }
        }
        return (documents.sorted { $0.created > $1.created }, unreadable)
    }
}
