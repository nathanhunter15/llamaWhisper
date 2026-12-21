import Foundation
import CoreML
import FluidAudio
import WhisperKit

public struct SpeechOptions: Sendable {
    public var model: SpeechModel
    public var separate: Bool
    public var spellings: [Spelling]
    public var vocabulary: [String]
    public var speakerCount: Int?
    public var voices: [Voice]
    public init(model: SpeechModel, separate: Bool = false, vocabulary: [String] = [], spellings: [Spelling] = [], speakerCount: Int? = nil, voices: [Voice] = []) {
        self.spellings = spellings
        self.voices = voices
        self.model = model; self.separate = separate; self.vocabulary = vocabulary; self.speakerCount = speakerCount
    }
}

struct Turn: Equatable {
    var id: String
    var start: Double
    var end: Double
}

struct TimedText {
    let start: Double
    let end: Double
    let text: String
    var space: Bool = true
}

struct SpeakerTimeline {
    var turns: [Turn] = []
    var embeddings: [String: [Float]] = [:]
    var note: String?
    var wordSpeakers: [Int: String] = [:]
    var matchedVoices: [String: UUID] = [:]

    /// Assign by overlap. Allow slight drift between the two models at word boundaries.
    func speaker(from start: Double, to end: Double) -> String? {
        let first = turns.partitionIndex { $0.start > end + 0.65 }
        var best: (String, Double)?
        var i = first
        while i > 0 {
            i -= 1
            let turn = turns[i]
            if turn.end < start - 0.65 && turn.start < start - 15 { break }
            let overlap = min(end, turn.end) - max(start, turn.start)
            guard overlap >= -0.65 else { continue }
            if best == nil || best!.1 < overlap { best = (turn.id, overlap) }
        }
        return best?.0
    }

    func labels(_ words: [TimedText]) -> [String?] {
        var ids = words.enumerated().map { index, word in
            wordSpeakers[index] ?? speaker(from: word.start, to: word.end)
        }
        guard !turns.isEmpty, ids.contains(nil), let first = words.first, let last = words.last else { return ids }
        // An ASR word can extend into a silence. Fill only short gaps within
        // a phrase where the surrounding evidence points to a single speaker.
        for phrase in VoiceMatching.phrases(words, offset: first.start, duration: last.end - first.start) {
            let known = Set(phrase.words.compactMap { ids[$0] })
            guard known.count == 1, let id = known.first else { continue }
            let anchors = phrase.words.filter { ids[$0] != nil }
            for i in phrase.words where ids[i] == nil {
                if anchors.contains(where: { j in
                    max(words[i].start, words[j].start) - min(words[i].end, words[j].end) <= 0.6
                }) { ids[i] = id }
            }
        }
        return ids
    }

    func passages(_ words: [TimedText]) -> [Passage] {
        let ids = labels(words)
        var rows: [Passage] = []
        for (index, token) in words.enumerated() {
            let word = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if word.isEmpty { continue }
            let who = ids[index]
            if let last = rows.last, last.speaker == who, token.start - last.end < 1.6,
               token.start - last.start < 24, last.text.count < 400,
               !(token.start - last.start > 10 && ".!?。！？".contains(last.text.last ?? " ")) {
                let gap = token.space && !",.!?:;%…)]}".contains(word.first ?? " ") ? " " : ""
                rows[rows.count - 1].text += gap + word
                rows[rows.count - 1].end = max(token.end, last.end)
            } else {
                rows.append(Passage(word, start: token.start, end: token.end, speaker: who))
            }
        }
        return rows
    }

    // Qwen returns clip-level timing. Decode turns separately instead of inventing word times.
    func boundaries(from start: Double, to end: Double) -> [Double] {
        var cuts = [start]
        var last: Turn?
        for turn in turns where turn.end > start && turn.start < end {
            if let p = last, p.id != turn.id {
                let middle = (p.end + turn.start) / 2
                if middle - cuts.last! > 0.65 && end - middle > 0.65 { cuts.append(middle) }
            }
            last = turn
        }
        return cuts + [end]
    }
}

extension Array {
    fileprivate func partitionIndex(where test: (Element) -> Bool) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (hi + lo) / 2
            if test(self[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}

/// One serial consumer per engine. A separate instance serves short dictations
/// so an hour-long import never has to finish before the shortcut works.
public actor SpeechEngine {
    private let store: ModelStore
    private var loaded: SpeechModel?
    private var parakeet: AsrManager?
    private var whisper: WhisperKit?
    private var qwen: QwenRecognizer?
    private var speakerModels: OfflineDiarizerModels?
    private var busy = false
    public init(store: ModelStore = ModelStore()) { self.store = store }

    public func unload() {
        guard !busy else { return }
        loaded = nil; parakeet = nil; qwen = nil; whisper = nil; speakerModels = nil
    }

    /// Run on the speech actor, independently of microphone setup. A small
    /// silent prediction also pays Parakeet's first-use cost while recording.
    public func prepareDictation(_ model: SpeechModel) async throws -> Bool {
        guard !busy else { throw AppError("The model is busy.") }
        guard loaded != model else { return false }
        busy = true
        defer { busy = false }
        try Task.checkCancellation()
        try await load(model)
        if parakeet != nil {
            try Task.checkCancellation()
            _ = try await decode([Float](repeating: 0, count: WaveWriter.rate), offset: 0, timeline: SpeakerTimeline())
        }
        return true
    }

    private func load(_ model: SpeechModel) async throws {
        guard store.installed(model) else { throw AppError("Download \(model.name) in Models, then try again.") }
        guard loaded != model else { return }
        loaded = nil; whisper = nil; parakeet = nil; qwen = nil
        let dir = store.folder(model)
        switch model {
        case .parakeet, .english:
            let weights = try AsrModels.loadLocal(from: dir, version: model == .parakeet ? .v3 : .v2)
            parakeet = AsrManager(models: weights)
        case .turbo, .large, .base:
            whisper = try await WhisperKit(WhisperKitConfig(modelFolder: dir.path, tokenizerFolder: dir,
                                                            verbose: false, prewarm: false, load: true, download: false))
        case .qwen:
            qwen = try QwenRecognizer(directory: dir)
        case .speakers: throw AppError("Choose a transcription model.")
        }
        loaded = model
    }

    private func speakerManager(count: Int?, conversation: Bool = false) throws -> OfflineDiarizerManager {
        guard store.installed(.speakers) else { throw AppError("Download Speaker recognition in Models.") }
        if speakerModels == nil {
            let dir = store.folder(.speakers)
            func part(_ name: String, _ cpu: Bool = false) throws -> MLModel {
                let config = MLModelConfiguration()
                config.computeUnits = cpu ? .cpuOnly : .all
                return try MLModel(contentsOf: dir.appendingPathComponent(name + ".mlmodelc"), configuration: config)
            }
            struct Parameters: Decodable {
                struct Tensor: Decodable { let data_base64: String }
                let tensors: [String: Tensor]
            }
            let data = try Data(contentsOf: dir.appendingPathComponent("plda-parameters.json"))
            let parameters = try JSONDecoder().decode(Parameters.self, from: data)
            guard let encoded = parameters.tensors["psi"]?.data_base64, let bytes = Data(base64Encoded: encoded),
                  !bytes.isEmpty, bytes.count % 4 == 0 else { throw AppError("The speaker data is damaged.") }
            let psi = bytes.withUnsafeBytes { $0.bindMemory(to: Float.self).map(Double.init) }
            speakerModels = try OfflineDiarizerModels(segmentationModel: part("Segmentation"), fbankModel: part("FBank", true),
                                                       embeddingModel: part("Embedding"), pldaRhoModel: part("PldaRho"),
                                                       pldaPsi: psi, compilationDuration: 0)
        }
        var config = OfflineDiarizerConfig.default
        if conversation {
            // Keep short responses when reconstructing the conversation.
            // More overlapping windows give clustering more evidence on short clips.
            config.embedding.minSegmentDurationSeconds = 0.25
            config.segmentation.stepRatio = 0.1
        }
        config.clustering.numSpeakers = count
        config.postProcessing.exclusiveSegments = true
        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: speakerModels!)
        return manager
    }

    /// Extract the same representation used to label meetings, without
    /// writing a sample or running a transcription model.
    public func voiceSample(_ audio: [Float]) async throws -> [Float] {
        guard !busy else { throw AppError("Speaker recognition is busy.") }
        guard audio.count >= 5 * WaveWriter.rate else { throw AppError("Speak for a little longer and try again.") }
        busy = true
        defer { busy = false }
        let manager = try speakerManager(count: nil)
        let result = try await manager.process(audio: audio)
        try Task.checkCancellation()
        let ids = Set(result.segments.map(\.speakerId))
        guard ids.count <= 1 else { throw AppError("I heard more than one voice. Try again with just one person speaking.") }
        let seconds = result.segments.reduce(0.0) { $0 + Double($1.endTimeSeconds - $1.startTimeSeconds) }
        guard seconds >= 4, let id = ids.first, let vector = result.speakerDatabase?[id],
              !vector.isEmpty, vector.allSatisfy(\.isFinite), vector.contains(where: { $0 != 0 }) else {
            throw AppError("Too little clear speech. Move closer to the microphone and try again.")
        }
        return Voice.unit(vector)
    }

    private func diarize(_ url: URL, count: Int?, progress: @escaping @Sendable (Double) -> Void) async throws -> SpeakerTimeline {
        let manager = try speakerManager(count: count, conversation: true)
        let result = try await manager.process(url) { n, total in
            if total > 0 { progress(0.18 * Double(n) / Double(total)) }
        }
        let turns = result.segments.map { Turn(id: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
            .sorted { $0.start < $1.start }
        return SpeakerTimeline(turns: turns, embeddings: result.speakerDatabase ?? [:])
    }

    public func transcribe(_ url: URL, options: SpeechOptions, frames: Range<Int>? = nil,
                           progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SpeechOutput {
        guard !busy else { throw AppError("The model is already transcribing another file.") }
        busy = true
        defer { busy = false }
        try Task.checkCancellation()
        try await load(options.model)
        var timeline = SpeakerTimeline()
        if options.separate {
            do { timeline = try await diarize(url, count: options.speakerCount, progress: progress) }
            catch {
                try Task.checkCancellation()
                timeline.note = "Couldn’t separate voices. " + error.localizedDescription
            }
        }
        let startProgress = options.separate ? 0.20 : 0.0
        progress(startProgress)
        if let parakeet {
            let terms = (options.spellings.map(\.preferred) + options.vocabulary).prefix(100).map { CustomVocabularyTerm(text: $0) }
            await parakeet.setCustomVocabulary(options.model == .parakeet ? terms : [])
        }
        var passages: [Passage] = []
        let seconds = qwen != nil ? 35 : whisper != nil ? 29 : AudioFiles.parakeetWindowSeconds
        try await AudioFiles.windows(url, seconds: seconds, frames: frames) { samples, offset, fraction in
            try Task.checkCancellation()
            if samples.contains(where: { abs($0) > 0.0005 }) {
                let words = try await self.decode(samples, offset: offset, timeline: timeline)
                var window = timeline
                if options.separate, !options.voices.isEmpty, !timeline.turns.isEmpty, words.count > 1 {
                    do {
                        window = try await self.refineSpeakers(words, samples: samples, offset: offset,
                                                               timeline: timeline, options: options)
                        timeline.embeddings = window.embeddings
                        timeline.matchedVoices = window.matchedVoices
                    } catch {
                        try Task.checkCancellation()
                        timeline.note = "Couldn’t compare phrases with saved voices. " + error.localizedDescription
                    }
                }
                passages.append(contentsOf: window.passages(words))
            }
            progress(startProgress + fraction * (1 - startProgress))
        }
        try Task.checkCancellation()
        PersonalDictionary(options.spellings).apply(to: &passages)
        return SpeechOutput(Revision(model: options.model, passages: passages, note: timeline.note), embeddings: timeline.embeddings, matchedVoices: timeline.matchedVoices)
    }

    private func refineSpeakers(_ words: [TimedText], samples: [Float], offset: Double,
                                timeline: SpeakerTimeline, options: SpeechOptions) async throws -> SpeakerTimeline {
        let manager = try speakerManager(count: options.speakerCount)
        return try await VoiceMatching.refine(words, samples: samples, offset: offset,
                                              timeline: timeline, options: options, manager: manager)
    }

    private func decode(_ samples: [Float], offset: Double, timeline: SpeakerTimeline) async throws -> [TimedText] {
        let duration = Double(samples.count) / 16000
        let end = offset + duration
        func timed(_ start: Double, _ finish: Double, _ text: String, space: Bool = true) -> TimedText {
            let t = min(max(0, start), max(0, duration - 0.01))
            return TimedText(start: t + offset, end: min(duration, max(t + 0.01, finish)) + offset, text: text, space: space)
        }
        if let parakeet {
            var state = try TdtDecoderState()
            var input = samples
            if input.count < 16000 { input.append(contentsOf: repeatElement(0, count: 16000 - input.count)) }
            let result = try await parakeet.transcribe(input, decoderState: &state)
            let words = buildWordTimings(from: result.tokenTimings ?? [])
            if !words.isEmpty { return words.map { timed($0.startTime, $0.endTime, $0.word) } }
            return [timed(0, duration, result.text)]
        }
        if let whisper {
            let settings = DecodingOptions(temperatureFallbackCount: 2, detectLanguage: true, skipSpecialTokens: true,
                                           wordTimestamps: true, concurrentWorkerCount: 1)
            let results: [TranscriptionResult] = try await whisper.transcribe(audioArray: samples, decodeOptions: settings)
            var tokens: [TimedText] = []
            for segment in results.flatMap(\.segments) {
                if let words = segment.words, !words.isEmpty {
                    for word in words {
                        tokens.append(timed(Double(word.start), Double(word.end), word.word,
                                            space: word.word.first?.isWhitespace == true))
                    }
                } else { tokens.append(timed(Double(segment.start), Double(segment.end), segment.text)) }
            }
            return tokens
        }
        if let qwen {
            let cuts = timeline.boundaries(from: offset, to: end)
            var rows: [TimedText] = []
            for (a, b) in zip(cuts, cuts.dropFirst()) {
                try Task.checkCancellation()
                let first = max(0, Int(((a - offset) * 16000).rounded()))
                let last = min(samples.count, Int(((b - offset) * 16000).rounded()))
                guard last > first else { continue }
                let result = try autoreleasepool { try qwen.transcribe(Array(samples[first..<last])) }
                if result.reachedContextLimit { throw AppError("Qwen reached its text limit. Try a shorter clip or another model.") }
                let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { rows.append(TimedText(start: a, end: b, text: text)) }
            }
            return rows
        }
        throw AppError("No model is loaded.")
    }
}
