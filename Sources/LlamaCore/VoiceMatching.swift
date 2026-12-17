import Foundation
import FluidAudio

/// A diarizer can assign several short replies to the same long turn. Compare
/// phrases with People before joining the words into transcript paragraphs.
struct VoiceMatching {
    struct Phrase {
        let words: Range<Int>
        let time: Range<Double>
    }

    static func phrases(_ words: [TimedText], offset: Double, duration: Double) -> [Phrase] {
        var result = [Phrase]()
        var start = 0
        for i in words.indices {
            let word = words[i]
            let last = i == words.count - 1
            let terminal = word.text.trimmingCharacters(in: .whitespacesAndNewlines).last.map {
                ".!?。！？".contains($0)
            } ?? false
            guard last || terminal || words[i + 1].start - word.end > 0.45 ||
                    word.end - words[start].start >= 4 else { continue }
            let a = max(0, words[start].start - offset)
            let b = min(duration, word.end - offset)
            if b - a >= 0.30 {
                result.append(Phrase(words: start..<(i + 1), time: a..<b))
            }
            start = i + 1
        }
        return result
    }

    static func match(_ vector: [Float], voices: [Voice], minimum: Float, margin: Float) -> UUID? {
        let scores = voices.map { ($0.id, Voice.similarity($0.vector, vector)) }.sorted { $0.1 > $1.1 }
        guard let best = scores.first, best.1 >= minimum,
              scores.count == 1 || best.1 - scores[1].1 >= margin else { return nil }
        return best.0
    }

    // Check each speaker independently. A borderline whole-recording score
    // needs support from multiple separate, unambiguous phrases.
    static func corroborate(_ timeline: SpeakerTimeline, words: [TimedText], phrases: [Phrase],
                            vectors: [[Float]], voices: [Voice]) -> [String: UUID] {
        let ids = timeline.labels(words)
        var votes = [String: [UUID: Int]]()
        for (phrase, vector) in zip(phrases, vectors) {
            let speakers = Set(phrase.words.compactMap { ids[$0] })
            guard speakers.count == 1, let key = speakers.first,
                  let id = match(vector, voices: voices, minimum: 0.35, margin: 0.16) else { continue }
            votes[key, default: [:]][id, default: 0] += 1
        }
        var matches = [String: UUID]()
        for (key, counts) in votes {
            guard counts.count == 1, let (id, count) = counts.first, count >= 2,
                  let vector = timeline.embeddings[key],
                  match(vector, voices: voices, minimum: 0.45, margin: 0.20) == id else { continue }
            matches[key] = id
        }
        return matches
    }

    static func refine(_ words: [TimedText], samples: [Float], offset: Double, timeline: SpeakerTimeline,
                       options: SpeechOptions, manager: OfflineDiarizerManager) async throws -> SpeakerTimeline {
        // Preserve distinct, confidently matched speakers in clean recordings.
        let rate = Double(WaveWriter.rate)
        let end = offset + Double(samples.count) / rate
        let active = Set(timeline.turns.lazy.filter { $0.end > offset && $0.start < end }.map(\.id))
        if active.count > 1 {
            let known = active.compactMap { key in
                match(timeline.embeddings[key] ?? [], voices: options.voices, minimum: 0.52, margin: 0.12)
            }
            if Set(known).count == active.count { return timeline }
        }
        let phrases = phrases(words, offset: offset, duration: Double(samples.count) / rate)
        guard phrases.count >= 2 else { return timeline }
        let vectors = try await manager.embedSpans(audioSource: ArrayAudioSampleSource(samples: samples),
                                                   spans: phrases.map(\.time))
        try Task.checkCancellation()
        var result = timeline
        let supported = corroborate(timeline, words: words, phrases: phrases, vectors: vectors, voices: options.voices)
        result.matchedVoices.merge(supported) { _, new in new }
        // Keep the acoustic boundaries if every active speaker now has
        // a distinct match, including those supported by repeated phrases.
        if active.count > 1 {
            let known = active.compactMap { key in
                supported[key] ?? match(timeline.embeddings[key] ?? [], voices: options.voices, minimum: 0.52, margin: 0.12)
            }
            if Set(known).count == active.count { return result }
        }
        // A short phrase is only a candidate. Require a stronger match on
        // pooled audio from this recording before changing speaker labels.
        var pools = [UUID: [Float]]()
        for (phrase, vector) in zip(phrases, vectors) {
            guard let id = match(vector, voices: options.voices, minimum: 0.35, margin: 0.16) else { continue }
            let remaining = 10 * WaveWriter.rate - (pools[id]?.count ?? 0)
            guard remaining > 0 else { continue }
            let start = Int(phrase.time.lowerBound * rate)
            let end = min(samples.count, Int(phrase.time.upperBound * rate))
            pools[id, default: []].append(contentsOf: samples[start..<end].prefix(remaining))
        }
        guard pools.count >= 2 else { return result }
        var confirmed = [UUID: [Float]]()
        for (id, audio) in pools where audio.count >= WaveWriter.rate * 3 / 2 {
            let source = ArrayAudioSampleSource(samples: audio)
            let span = 0.0..<(Double(audio.count) / rate)
            if let vector = try await manager.embedSpans(audioSource: source, spans: [span]).first,
               match(vector, voices: options.voices, minimum: 0.52, margin: 0.12) == id {
                confirmed[id] = Voice.unit(vector)
            }
        }
        guard confirmed.count >= 2, confirmed.count <= (options.speakerCount ?? Int.max) else { return result }
        var keys = [UUID: String]()
        for (id, vector) in confirmed {
            let key = timeline.embeddings.keys.sorted().first {
                supported[$0] == id || match(timeline.embeddings[$0] ?? [], voices: options.voices, minimum: 0.52, margin: 0.12) == id
            } ?? "profile-\(id)"
            keys[id] = key
            result.matchedVoices[key] = id
            result.embeddings[key] = vector
        }
        for (phrase, vector) in zip(phrases, vectors) {
            let ranked = options.voices.map { voice -> (UUID, Float) in
                let score = Voice.similarity(voice.vector, vector)
                guard let ref = confirmed[voice.id] else { return (voice.id, score) }
                return (voice.id, (score + Voice.similarity(ref, vector)) / 2)
            }.sorted { $0.1 > $1.1 }
            guard let best = ranked.first, let key = keys[best.0], ranked.count > 1 else { continue }
            let lead = best.1 - ranked[1].1
            // A brief reply has little acoustic context. Require both the
            // enrolled voice and pooled speech to agree with a clear margin.
            let brief = phrase.time.upperBound - phrase.time.lowerBound < 1
            let agrees = brief && lead >= 0.18 && best.1 >= 0.15 &&
                match(vector, voices: options.voices, minimum: 0.15, margin: 0.18) == best.0
            guard (best.1 >= 0.25 && lead >= 0.12) || agrees else { continue }
            for index in phrase.words { result.wordSpeakers[index] = key }
        }
        return result
    }
}
