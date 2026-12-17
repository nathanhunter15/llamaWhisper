import Foundation

extension Library {
    /// Copy the media and current edits as a single unit. Neither the original
    /// dictations nor the new recording depend on the other's files.
    public func groupDictations(_ items: [Document]) throws -> Document {
        guard Set(items.map(\.id)).count == items.count, items.count >= 2,
              items.allSatisfy({ $0.kind == .dictation && !$0.busy && $0.chapters.count == 1 })
        else { throw AppError("Select at least two finished dictations.") }

        let ordered = items.sorted { $0.created < $1.created }
        var result = Document(title: "", kind: .recording, source: .mic)
        if ordered.allSatisfy({ $0.microphoneName == ordered.first?.microphoneName }) {
            result.microphoneName = ordered.first?.microphoneName
        }
        let fm = FileManager.default
        let staging = recordings.appendingPathComponent(".group-\(result.id)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        for doc in ordered {
            try Task.checkCancellation()
            var part = doc.chapters[0]
            let original = audio(doc.id, part.id)
            part.id = UUID()
            part.title = doc.created.formatted(date: .abbreviated, time: .standard)
            let copy = staging.appendingPathComponent(audio(result.id, part.id).lastPathComponent)
            do {
                try fm.copyItem(at: original, to: copy)
                let details = try AudioFiles.summary(copy)
                part.duration = details.duration
                part.peaks = details.peaks
            } catch {
                throw AppError("Couldn’t copy the dictation from \(part.title). \(error.localizedDescription)")
            }
            result.chapters.append(part)
            for person in doc.participants where result.participant(person.id) == nil {
                result.participants.append(person)
            }
        }
        result.title = result.text.split(whereSeparator: \.isWhitespace).prefix(7).joined(separator: " ")
        if result.title.isEmpty { result.title = "Grouped dictations" }
        try JSONEncoder().encode(result).write(to: staging.appendingPathComponent("Recording.json"), options: .atomic)
        try fm.moveItem(at: staging, to: directory(result.id))
        return result
    }
}
