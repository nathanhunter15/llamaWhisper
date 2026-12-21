import Foundation
import LlamaCore

/// One session owns a dictation's model, dictionary snapshot and contiguous
/// prefix. Only the completed recording is ever saved as text or pasted.
@MainActor
final class DictationSession {
    private let engine: SpeechEngine
    private let url: URL
    private let options: SpeechOptions
    private var work: Task<Void, Never>?
    private var prefix: [Passage] = []
    private(set) var through = 0
    private(set) var timing: DictationTiming
    private(set) var stopped: Double?
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(engine: SpeechEngine, url: URL, options: SpeechOptions, background: Bool,
         after previous: Task<Void, Never>? = nil) {
        self.engine = engine
        self.url = url
        self.options = options
        timing = DictationTiming(model: options.model, dictionaryCount: options.spellings.count,
                                 backgroundEnabled: background && [.parakeet, .english].contains(options.model))
        work = Task(priority: .userInitiated) { [self] in
            await previous?.value
            defer { work = nil }
            guard !Task.isCancelled else { return }
            let start = now
            do {
                let loaded = try await engine.prepareDictation(options.model)
                timing.alreadyLoaded = !loaded
            } catch {
                // Normal transcription retries loading and reports any real error.
                timing.fallback = true
            }
            timing.prepared = now - start
        }
    }

    /// Called from the existing meter on the main actor. Never queue work
    /// behind a slow decoder. The final pass handles any remaining frames.
    func advance(seconds: Double) {
        guard timing.backgroundEnabled, stopped == nil, !timing.fallback, work == nil,
              seconds > Double(through) / Double(WaveWriter.rate) + Double(AudioFiles.parakeetWindowSeconds) else { return }
        let available = Int((seconds * Double(WaveWriter.rate)).rounded())
        work = Task(priority: .userInitiated) { [self] in
            defer { work = nil }
            do {
                try Task.checkCancellation()
                guard let cut = try await AudioFiles.dictationCut(url, from: through, available: available),
                      stopped == nil else { return }
                try Task.checkCancellation()
                let start = now
                defer { timing.backgroundWork += now - start }
                let result = try await engine.transcribe(url, options: options, frames: through..<cut)
                try Task.checkCancellation()
                prefix.append(contentsOf: result.revision.passages)
                through = cut
                if stopped == nil { timing.backgroundAudio = Double(cut) / Double(WaveWriter.rate) }
            } catch {
                timing.fallback = true
            }
        }
    }

    func waitForCurrentWork() async { await work?.value }

    func markStop() {
        if stopped == nil { stopped = now }
    }

    func cancel() -> Task<Void, Never>? {
        markStop()
        work?.cancel()
        return work
    }

    func finish(duration: Double) async throws -> SpeechOutput {
        markStop()
        timing.audioFinalization = now - (stopped ?? now)
        let waiting = now
        await waitForCurrentWork()
        timing.pendingWork = now - waiting
        try Task.checkCancellation()
        let count = Int((duration * Double(WaveWriter.rate)).rounded())
        let start = now
        defer { timing.finalWork = now - start }
        if through > 0 && through < count && !timing.fallback {
            do {
                var output = try await engine.transcribe(url, options: options, frames: through..<count)
                output.revision.passages = prefix + output.revision.passages
                return output
            } catch {
                try Task.checkCancellation()
            }
        }
        if through > 0 { timing.fallback = true }
        return try await engine.transcribe(url, options: options)
    }

    func complete(_ outcome: DictationTiming.Outcome, deliveryStart: Double? = nil) -> DictationTiming {
        let end = now
        timing.afterStop = end - (stopped ?? end)
        timing.delivery = deliveryStart.map { end - $0 } ?? 0
        timing.outcome = outcome
        return timing
    }
}
