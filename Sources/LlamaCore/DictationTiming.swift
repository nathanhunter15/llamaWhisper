import Foundation

/// Stored only with its dictation. Stage durations can overlap with recording.
public struct DictationTiming: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        case pasted, copied, saved, empty, failed
    }
    public let model: SpeechModel
    public let dictionaryCount: Int
    public let backgroundEnabled: Bool
    public var prepared: Double = 0
    public var alreadyLoaded = false
    public var audioFinalization: Double = 0
    public var backgroundAudio: Double = 0
    public var backgroundWork: Double = 0
    public var pendingWork: Double = 0
    public var finalWork: Double = 0
    public var delivery: Double = 0
    public var afterStop: Double = 0
    public var fallback = false
    public var outcome: Outcome = .failed
    public var transcription: Double { backgroundWork + finalWork }

    public init(model: SpeechModel, dictionaryCount: Int, backgroundEnabled: Bool) {
        self.model = model
        self.dictionaryCount = dictionaryCount
        self.backgroundEnabled = backgroundEnabled
    }
}
