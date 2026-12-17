import AVFoundation
import SwiftUI
import LlamaCore

@MainActor @Observable
final class Microphones {
    private let defaults: UserDefaults
    private let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                                           mediaType: .audio, position: .unspecified)
    private(set) var inputs: [AudioInput] = []
    private(set) var system: AudioInput?
    var selection: String {
        didSet { defaults.set(selection, forKey: "microphone") }
    }
    var current: AudioInput? { selection.isEmpty ? system : inputs.first { $0.id == selection } }
    init(defaults: UserDefaults) {
        self.defaults = defaults
        selection = defaults.string(forKey: "microphone") ?? ""
        refresh()
    }
    func refresh() {
        let preferred = AVCaptureDevice.default(for: .audio).map(AudioInput.init)
        var all = devices.devices.filter { $0.isConnected }.map(AudioInput.init)
        if let preferred, !all.contains(preferred) { all.insert(preferred, at: 0) }
        if system != preferred { system = preferred }
        if inputs != all { inputs = all }
    }
}

struct MicrophoneMenu: View {
    let studio: Studio
    var maxWidth: CGFloat = 198
    private var active: Document? { studio.documents.first { $0.id == studio.recorder?.document } }
    private var name: String {
        if let active {
            return active.source == .system ? "Mac audio" : (active.microphoneName ?? "Microphone")
        }
        return studio.microphones.current?.name ?? "Choose a microphone"
    }
    var body: some View {
        @Bindable var mics = studio.microphones
        Menu {
            Picker("Microphone", selection: $mics.selection) {
                Text("System default").tag("")
                if !mics.selection.isEmpty && mics.current == nil {
                    Text("Unavailable").tag(mics.selection).disabled(true)
                }
                ForEach(mics.inputs) { input in Text(input.name).tag(input.id) }
            }.pickerStyle(.inline)
        } label: {
            Label(name, systemImage: active?.source == .system ? "speaker.wave.2" : "mic")
                .lineLimit(1).truncationMode(.middle)
        }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: maxWidth, alignment: .trailing)
            .tint(.secondary).disabled(studio.live || studio.sampling)
            .help(name).accessibilityLabel("Microphone, " + name)
            .task {
                while !Task.isCancelled {
                    if !studio.live && !studio.sampling { mics.refresh() }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
    }
}

struct RecordingMenus: View {
    let studio: Studio
    var body: some View {
        HStack(spacing: 14) {
            MicrophoneMenu(studio: studio)
            RecordingModelMenu(studio: studio).disabled(studio.live)
        }.frame(maxWidth: 405, alignment: .trailing)
    }
}

struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                Text("Back").font(.system(size: 13, weight: .medium))
            }.padding(.horizontal, 9).frame(height: 28)
                .background(Color.primary.opacity(0.06), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).help("Back (⌘[)")
    }
}

@MainActor @Observable
final class RecordingDraft {
    let memo: Bool
    var title = ""
    var input: CaptureSource
    var separate: Bool
    init(memo: Bool, input: CaptureSource, separate: Bool) {
        self.memo = memo; self.input = input; self.separate = separate
    }
}

struct RecordingSetup: View {
    let studio: Studio
    @Bindable var draft: RecordingDraft
    @FocusState private var editing: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BackButton { studio.back() }
                Spacer()
                if draft.input == .system {
                    Label("Mac audio", systemImage: "speaker.wave.2").foregroundStyle(.secondary)
                    RecordingModelMenu(studio: studio)
                } else {
                    RecordingMenus(studio: studio)
                }
            }.padding(.horizontal, 30).frame(height: 78)
            Spacer()
            VStack(spacing: 0) {
                Text(draft.memo ? "Voice memo" : "New recording")
                    .font(.system(size: 29, weight: .semibold))
                TextField("Title (optional)", text: $draft.title)
                    .textFieldStyle(.plain).multilineTextAlignment(.center)
                    .font(.system(size: 17)).focused($editing).onSubmit { editing = false }
                    .padding(.horizontal, 14).frame(width: 360, height: 46)
                    .background(Color.primary.opacity(0.043), in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(editing ? Color.coral.opacity(0.65) : .hairline))
                    .padding(.top, 20)
                if !draft.memo {
                    Picker("Audio", selection: $draft.input) {
                        ForEach(CaptureSource.allCases) { input in Text(input.label).tag(input) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 360).padding(.top, 14)
                }
                Button { studio.startDraft() } label: {
                    VStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Color.coral.opacity(0.10))
                            Circle().strokeBorder(Color.coral.opacity(0.35), lineWidth: 1.5).padding(6)
                            Circle().fill(Color(red: 0.91, green: 0.27, blue: 0.20)).padding(12)
                            Image(systemName: draft.input == .system ? "speaker.wave.2.fill" : "mic.fill")
                                .font(.system(size: 32, weight: .medium)).foregroundStyle(.white)
                        }.frame(width: 104, height: 104)
                        Text("Start recording").font(.system(size: 15, weight: .medium))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Start recording")
                    .disabled(studio.live || studio.quickJob != nil || studio.sampling)
                    .padding(.top, 30)
                if studio.installed.contains(.speakers) {
                    Toggle("Separate speakers", isOn: $draft.separate)
                        .foregroundStyle(.secondary).padding(.top, 22)
                }
            }
            Spacer()
            Spacer().frame(height: 54)
        }
    }
}
