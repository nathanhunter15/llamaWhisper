import Foundation
import Testing
@testable import LlamaCore

@Test func briefRepliesStaySeparateEvenWhenTheWordsRepeat() {
    let timeline = SpeakerTimeline(turns: [
        Turn(id: "a", start: 0, end: 0.8),
        Turn(id: "b", start: 1.25, end: 1.9),
        Turn(id: "a", start: 2.2, end: 2.55)
    ])
    let words = [
        TimedText(start: 0, end: 0.95, text: "Hello."),
        TimedText(start: 1.1, end: 2, text: "Hello."),
        TimedText(start: 2.1, end: 2.7, text: "Yes.")
    ]
    #expect(timeline.passages(words).map(\.speaker) == ["a", "b", "a"])
}

@Test func fillShortTimingGapOnlyWithinTheSameUnambiguousPhrase() {
    let words = [
        TimedText(start: 0, end: 0.45, text: "Ready?"),
        TimedText(start: 2, end: 2.16, text: "Can"),
        TimedText(start: 2.16, end: 2.46, text: "we"),
        TimedText(start: 2.46, end: 3.3, text: "begin?"),
        TimedText(start: 5, end: 5.5, text: "Later.")
    ]
    let timeline = SpeakerTimeline(turns: [
        Turn(id: "a", start: 0, end: 0.4),
        Turn(id: "b", start: 3.05, end: 3.55)
    ])
    #expect(timeline.labels(words) == ["a", "b", "b", "b", nil])
    #expect(timeline.passages(words).map(\.text) == ["Ready?", "Can we begin?", "Later."])
    var conflict = timeline
    conflict.wordSpeakers[2] = "a"
    #expect(conflict.labels(words)[1] == nil)
}

@Test func aWeakerVoiceNeedsTwoConsistentPhrasesAndAnIndependentMatch() throws {
    let voices = [Voice(name: "Host", vector: [1, 0, 0]), Voice(name: "Guest", vector: [0, 1, 0])]
    let weak: [Float] = [0.1, 0.47, 0.88]
    let timeline = SpeakerTimeline(turns: [Turn(id: "s", start: 0, end: 4)], embeddings: ["s": weak])
    let words = [
        TimedText(start: 0, end: 1.3, text: "Good morning."),
        TimedText(start: 1.6, end: 3.4, text: "Let's start.")
    ]
    let phrases = VoiceMatching.phrases(words, offset: 0, duration: 4)
    func evidence(_ v: [[Float]]) -> [String: Foundation.UUID] {
        VoiceMatching.corroborate(timeline, words: words, phrases: phrases, vectors: v, voices: voices)
    }
    #expect(evidence([weak, [0, 0, 1]]).isEmpty)
    #expect(evidence([weak, voices[0].vector]).isEmpty)
    #expect(evidence([voices[0].vector, voices[0].vector]).isEmpty)
    let matches = evidence([weak, weak])
    #expect(matches["s"] == voices[1].id)
    var document = Document(title: "Meeting", kind: .recording)
    document.chapters = [Chapter(model: .parakeet, separate: true)]
    let revision = Revision(model: .parakeet, passages: timeline.passages(words))
    document.integrate(SpeechOutput(revision, embeddings: timeline.embeddings, matchedVoices: matches),
                       chapterID: document.chapters[0].id)
    let person = try #require(document.participants.first)
    #expect(person.suggestion(in: voices)?.id == voices[1].id)
    #expect(person.suggestion(in: [voices[0]]) == nil)
    #expect(!person.named && person.profileID == nil)
    #expect(Participant(label: "Speaker", vector: weak).suggestion(in: voices) == nil)
}
