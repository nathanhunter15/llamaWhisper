import SwiftUI
import LlamaCore

struct DictationTimingsView: View {
    let studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: UUID?
    @State private var copied = false

    struct Row: Identifiable {
        let id: UUID
        let date: Date
        let duration: Double
        let timing: DictationTiming

        init?(_ doc: Document) {
            guard doc.kind == .dictation, let stats = doc.dictationTiming else { return nil }
            id = doc.id
            date = doc.created
            duration = doc.duration
            timing = stats
        }
    }

    static func csv(_ rows: [Row]) -> String {
        let header = "started_utc,model,audio_s,after_stop_s,transcription_s,model_ready,preparation_s,background_enabled,background_audio_s,background_work_s,audio_finalization_s,pending_work_s,final_work_s,delivery_s,dictionary_entries,fallback,result"
        return ([header] + rows.map { row in
            let t = row.timing
            func s(_ d: Double) -> String { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), d) }
            let fields = [row.date.ISO8601Format(), t.model.rawValue, s(row.duration), s(t.afterStop),
                          s(t.transcription), String(t.alreadyLoaded), s(t.prepared), String(t.backgroundEnabled),
                          s(t.backgroundAudio), s(t.backgroundWork), s(t.audioFinalization), s(t.pendingWork), s(t.finalWork),
                          s(t.delivery), String(t.dictionaryCount), String(t.fallback), t.outcome.rawValue]
            return fields.joined(separator: ",")
        }).joined(separator: "\n")
    }

    private func seconds(_ value: Double) -> String {
        value < 0.01 ? String(format: "%.0f ms", value * 1000) : String(format: "%.2f s", value)
    }

    var body: some View {
        let rows = studio.documents.compactMap(Row.init)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Dictation timing").font(.title2.bold())
                Spacer()
                Button(copied ? "Copied" : "Copy CSV") {
                    PasteTarget.copy(Self.csv(rows))
                    copied = true
                }.disabled(rows.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("After stop measures the wait until llamaWhisper sends the paste, copies the text or saves the result. Transcription includes work done while you speak.")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if rows.isEmpty {
                Spacer()
                Text("Your next dictation will appear here.").frame(maxWidth: .infinity).foregroundStyle(.secondary)
                Spacer()
            } else {
                HStack {
                    Text("Started")
                    Spacer()
                    columns("Audio", "Transcription", "After stop")
                }.font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            Divider()
                            Button {
                                expanded = expanded == row.id ? nil : row.id
                            } label: {
                                HStack {
                                    Image(systemName: expanded == row.id ? "chevron.down" : "chevron.right")
                                        .frame(width: 12).foregroundStyle(.secondary)
                                    Text(row.date.formatted(date: .abbreviated, time: .standard))
                                    Spacer()
                                    columns(clockText(row.duration), seconds(row.timing.transcription),
                                            row.timing.outcome == .failed ? "Failed" : seconds(row.timing.afterStop))
                                }.padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if expanded == row.id { details(row.timing) }
                        }
                    }
                }
            }
            Text("Timings stay on this Mac with each dictation. The CSV excludes audio and text.")
                .font(.caption).foregroundStyle(.secondary)
        }.monospacedDigit().padding(22).frame(width: 560, height: 440)
    }

    private func columns(_ audio: String, _ work: String, _ wait: String) -> some View {
        Group {
            Text(audio).frame(width: 64, alignment: .trailing)
            Text(work).frame(width: 102, alignment: .trailing)
            Text(wait).frame(width: 86, alignment: .trailing)
        }
    }

    private func metric(_ label: String, value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }

    private func details(_ t: DictationTiming) -> some View {
        VStack(spacing: 6) {
            metric(t.model.name, value: t.alreadyLoaded ? "Already loaded" : seconds(t.prepared) + " to prepare")
            metric("Dictionary entries", value: String(t.dictionaryCount))
            metric("Audio transcribed before stop", value: t.backgroundEnabled ? clockText(t.backgroundAudio) : "Off")
            metric("Background work", value: seconds(t.backgroundWork))
            metric("Finishing the recording", value: seconds(t.audioFinalization))
            if t.pendingWork > 0.005 {
                metric("Waiting for work already in progress", value: seconds(t.pendingWork))
            }
            metric("Final transcription", value: seconds(t.finalWork))
            metric("Delivery", value: seconds(t.delivery))
            metric("Result", value: t.outcome.rawValue.capitalized)
            if t.fallback { Text("Retried with the full recording.") }
        }.font(.callout).padding(.leading, 20).padding(.bottom, 14)
    }
}
