import SwiftUI
import LlamaCore

struct VoiceEnrollmentView: View {
    let studio: Studio
    let back: () -> Void
    @State private var levels = Levels()
    @State private var run: UUID?
    @State private var sampler: VoiceSampler?
    @State private var processing = false
    @State private var vector: [Float]?
    @State private var name = ""
    @State private var problem: String?
    @FocusState private var editing: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var existing: Voice? {
        studio.voices.first { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BackButton(action: back)
                Spacer()
                if vector == nil { MicrophoneMenu(studio: studio, maxWidth: 250) }
            }.padding(.horizontal, 22).frame(height: 60)
            Divider()
            Spacer()
            VStack(spacing: 16) {
                if let vector {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 38, weight: .light)).foregroundStyle(Color.coral)
                    Text("Who’s speaking?").font(.title.weight(.semibold))
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                        .controlSize(.large).frame(width: 280).focused($editing)
                        .onAppear { editing = true }
                    if existing != nil {
                        Text("This will update an existing voice profile.").foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Record again") {
                            self.vector = nil; levels.reset(); name = ""; problem = nil
                        }
                        Button(existing == nil ? "Save voice" : "Add sample") {
                            if studio.enroll(name: trimmed, vector: vector) { back() }
                            else { problem = "Couldn’t save the voice profile." }
                        }.keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
                    }.controlSize(.large)
                } else if processing {
                    ProgressView().controlSize(.small)
                    Text("Checking the sample…").foregroundStyle(.secondary)
                } else {
                    Text(run == nil ? "Add a person" : "Keep talking")
                        .font(.title.weight(.semibold))
                    Text("Speak naturally for 15 seconds. You can read this aloud.")
                        .foregroundStyle(.secondary)
                    Text("This morning I opened the window to see what the weather was like. The street was still quiet, so I put on my shoes and went for a walk before breakfast.")
                        .font(.system(size: 16)).lineSpacing(4).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(17).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    if let sampler {
                        HStack(spacing: 12) {
                            Circle().fill(Color.coral).frame(width: 8, height: 8)
                            Waveform(peaks: levels.samples, live: true).frame(width: 182, height: 32)
                            Text(clockText(levels.seconds)).monospacedDigit()
                            Button("Finish") { sampler.finish() }.disabled(levels.seconds < 5)
                        }
                    } else {
                        Button { problem = nil; levels.reset(); run = UUID() } label: {
                            Label("Record sample", systemImage: "mic.fill")
                        }.buttonStyle(SolidButton(recording: true))
                            .disabled(studio.live || studio.sampling || run != nil)
                    }
                }
                if let problem {
                    Text(problem).foregroundStyle(.red).font(.callout).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(width: 440)
            Spacer()
            Text("Only add someone with their permission. The voice profile stays on this Mac. The sample audio isn’t saved.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(width: 400).fixedSize(horizontal: false, vertical: true).padding(.bottom, 22)
        }
        .task(id: run) {
            guard let run else { return }
            await record(run)
        }
    }

    private func record(_ id: UUID) async {
        guard !studio.live, !studio.sampling else { run = nil; return }
        studio.microphones.refresh()
        guard let input = studio.microphones.current else {
            problem = "Choose a connected microphone."
            run = nil
            return
        }
        studio.player.stop()
        studio.sampling = true
        defer {
            sampler = nil
            processing = false
            studio.sampling = false
            run = nil
        }
        let capture = VoiceSampler { [weak levels] seconds, peak in
            Task { @MainActor in levels?.append(seconds, peak) }
        }
        sampler = capture
        do {
            let samples = try await capture.record(microphoneID: input.id)
            try Task.checkCancellation()
            processing = true
            let result = try await SpeechEngine(store: studio.store).voiceSample(samples)
            try Task.checkCancellation()
            guard run == id else { return }
            name = Participant(label: "", vector: result).suggestion(in: studio.voices)?.name ?? ""
            vector = result
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

extension Studio {
    func enroll(name: String, vector: [Float]) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !vector.isEmpty, vector.allSatisfy(\.isFinite), vector.contains(where: { $0 != 0 }) else { return false }
        var list = voices
        if let index = list.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }) {
            guard list[index].vector.count == vector.count else { return false }
            list[index].learn(vector)
        } else {
            list.append(Voice(name: clean, vector: vector))
        }
        return saveVoiceList(list)
    }
}
