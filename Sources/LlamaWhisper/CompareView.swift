import SwiftUI
import LlamaCore

/// The candidate stays in memory until the user chooses to keep it.
struct CompareView: View {
    let studio: Studio
    let job: Job
    @Environment(\.dismiss) private var dismiss
    @State private var model: SpeechModel?
    @State private var result: SpeechOutput?
    @State private var elapsed: TimeInterval = 0
    @State private var error: String?
    @State private var progress = 0.0
    @State private var running: Task<Void, Never>?
    @State private var runID: UUID?
    var part: Chapter? { studio.find(job) }
    var options: [SpeechModel] {
        SpeechModel.transcribers.filter { studio.installed.contains($0) && $0 != part?.revision?.model }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Compare models").font(.title2.weight(.semibold))
                Spacer()
                if let part { Text(clockText(part.duration)).monospacedDigit().foregroundStyle(.secondary) }
            }
            if options.isEmpty {
                Text("Download another model to compare it with this transcript.")
                HStack {
                    Button("Models…") { studio.dialog = .tools(.models) }
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            } else {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(part?.revision?.model.name ?? "Current transcript").fontWeight(.medium).frame(height: 26)
                        transcript(part?.revision?.text ?? "")
                    }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Model", selection: $model) {
                            ForEach(options) { m in Text(m.name).tag(Optional(m)) }
                        }.labelsHidden().disabled(running != nil).frame(height: 26)
                            .onChange(of: model) { _, _ in result = nil; error = nil }
                        if let result { transcript(result.revision.text) }
                        else {
                            VStack(spacing: 10) {
                                if running != nil {
                                    if progress > 0 { ProgressView(value: progress).frame(width: 168) }
                                    else { ProgressView().controlSize(.small) }
                                    Text(progress == 0 ? "Loading model…" : "Transcribing…").foregroundStyle(.secondary)
                                    Button("Stop") { cancel() }
                                } else {
                                    if let error { Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                                    Button("Transcribe") { start() }.buttonStyle(SolidButton())
                                }
                            }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }.frame(maxWidth: .infinity)
                }.frame(height: 320)
                HStack {
                    if result != nil {
                        Text("Transcribed in \(elapsed.formatted(.number.precision(.fractionLength(1)))) s")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Keep as new version") {
                        guard let result else { return }
                        studio.edit(job.doc) { doc in
                            doc.integrate(result, chapterID: job.part)
                            if let index = doc.chapters.firstIndex(where: { $0.id == job.part }) {
                                doc.chapters[index].model = result.revision.model
                            }
                        }
                        dismiss()
                    }.disabled(result == nil).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(26).frame(width: options.isEmpty ? 430 : 750)
            .onAppear { model = options.first }.onDisappear { cancel() }
    }
    func transcript(_ text: String) -> some View {
        ScrollView {
            Text(text.isEmpty ? "No speech detected." : text)
                .font(.system(size: 14)).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled).padding(14)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
    }
    func cancel() { runID = nil; running?.cancel(); running = nil }
    func start() {
        guard let part, let model, running == nil else { return }
        error = nil; result = nil; progress = 0
        let run = UUID()
        runID = run
        let file = studio.library.audio(job.doc, job.part)
        let options = SpeechOptions(model: model, separate: part.separate, spellings: studio.spellings, speakerCount: part.speakerCount, voices: studio.voices)
        running = Task {
            let engine = SpeechEngine(store: studio.store)
            defer { if run == runID { running = nil } }
            do {
                let start = ProcessInfo.processInfo.systemUptime
                let output = try await engine.transcribe(file, options: options) { value in
                    Task { @MainActor in if run == runID { progress = value } }
                }
                guard run == runID else { return }
                elapsed = ProcessInfo.processInfo.systemUptime - start
                result = output
            } catch { if run == runID { self.error = error.localizedDescription } }
        }
    }
}
