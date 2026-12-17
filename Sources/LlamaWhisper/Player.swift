import SwiftUI
import AVFoundation
import LlamaCore

@MainActor @Observable
final class Player {
    var chapter: UUID?
    var position = 0.0
    var playing = false
    var rate: Float = 1 { didSet { audio?.rate = rate } }
    var problem: String?
    private var audio: AVAudioPlayer?
    @ObservationIgnored private var clock: Task<Void, Never>?
    var offset = 0.0

    func stop() {
        clock?.cancel(); clock = nil; audio?.stop(); audio = nil
        chapter = nil; playing = false; position = 0; offset = 0
    }
    func pause() {
        clock?.cancel(); clock = nil; audio?.pause(); playing = false
    }
    func seek(_ time: Double, in doc: Document, library: Library, play: Bool) {
        let parts = doc.chapters.filter { $0.duration > 0 && $0.state != .recording }
        var elapsed = 0.0
        for (index, part) in parts.enumerated() {
            if time < elapsed + part.duration || index == parts.count - 1 {
                do {
                    pause()
                    if chapter != part.id {
                        let url = library.audio(doc.id, part.id)
                        audio = try AVAudioPlayer(contentsOf: url)
                        audio?.enableRate = true
                        chapter = part.id
                    }
                    offset = elapsed
                    position = max(elapsed, min(time, elapsed + part.duration))
                    audio?.currentTime = position - elapsed
                    audio?.rate = rate
                    guard play else { return }
                    guard audio?.play() == true else { throw AppError("Couldn’t play this recording.") }
                    playing = true
                    clock = Task { [weak self] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                            guard let self, let player = self.audio else { return }
                            self.position = self.offset + player.currentTime
                            if !player.isPlaying {
                                if index + 1 < parts.count {
                                    self.seek(self.offset + part.duration + 0.0001, in: doc, library: library, play: true)
                                } else { self.stop() }
                                return
                            }
                        }
                    }
                } catch { stop(); problem = error.localizedDescription }
                return
            }
            elapsed += part.duration
        }
    }
    func toggle(_ doc: Document, library: Library) {
        if playing { pause() } else { seek(position >= doc.duration ? 0 : position, in: doc, library: library, play: true) }
    }
}

struct Waveform: View {
    let peaks: [Float]
    var fraction: Double = 1
    var live = false
    var ticks: [Double] = []
    var body: some View {
        Canvas { context, size in
            let gap: CGFloat = live ? 3.6 : 3.2
            let bars = max(1, Int(size.width / gap))
            let height = size.height
            let mid = height / 2
            for i in 0..<bars {
                let a = live ? peaks.count - bars + i : peaks.count * i / bars
                let b = live ? a + 1 : max(a + 1, peaks.count * (i + 1) / bars)
                let value = a >= 0 && b <= peaks.count ? (peaks[a..<b].max() ?? 0) : 0
                let h = max(2, CGFloat(pow(max(0, value), live ? 0.55 : 0.9)) * height)
                let rect = CGRect(x: CGFloat(i) * gap, y: mid - h / 2, width: live ? 2.25 : 1.9, height: h)
                let tint: Color = live ? .coral : Double(i) < fraction * Double(bars) ? .coral : .secondary.opacity(0.53)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tint))
            }
            for t in ticks {
                let x = size.width * t
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: height)), with: .color(.primary.opacity(0.65)))
            }
        }
        .accessibilityHidden(true)
    }
}

struct Playback: View {
    let studio: Studio
    let doc: Document
    @State private var drag: Double?
    @State private var envelope: [Float] = []
    private var player: Player { studio.player }
    private var value: Double { drag ?? player.position }
    var body: some View {
        HStack(spacing: 14) {
            Button { player.toggle(doc, library: studio.library) } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 16))
                    .frame(width: 32, height: 32).contentShape(Circle())
            }.buttonStyle(.plain).help(player.playing ? "Pause" : "Play")
            .accessibilityLabel(player.playing ? "Pause" : "Play")
            Text(clockText(value)).monospacedDigit().font(.callout)
            GeometryReader { proxy in
                Waveform(peaks: envelope, fraction: value / max(doc.duration, 0.001),
                         ticks: doc.chapters.dropFirst().map { doc.offset(of: $0.id) / max(0.001, doc.duration) })
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                        drag = doc.duration * min(1, max(0, gesture.location.x / max(proxy.size.width, 1)))
                    }.onEnded { _ in
                        if let drag { player.seek(drag, in: doc, library: studio.library, play: player.playing) }
                        drag = nil
                    })
                    .accessibilityElement()
                    .accessibilityLabel("Playback position")
                    .accessibilityValue(clockText(value))
                    .accessibilityAdjustableAction { direction in
                        player.seek(min(doc.duration, max(0, value + (direction == .increment ? 5 : -5))),
                                    in: doc, library: studio.library, play: player.playing)
                    }
            }.frame(height: 34)
            Text(clockText(doc.duration)).monospacedDigit().font(.callout).foregroundStyle(.secondary)
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { speed in
                    Button("\(speed.formatted())×") { player.rate = Float(speed) }
                }
            } label: { Text("\(player.rate.formatted())×").monospacedDigit().frame(minWidth: 28) }
            .menuStyle(.borderlessButton).fixedSize().tint(.secondary).help("Playback speed")
        }
        .padding(.horizontal, 24).frame(height: 68)
        .task(id: doc.chapters.map(\.duration)) {
            envelope = doc.chapters.flatMap { part -> [Float] in
                guard !part.peaks.isEmpty else { return [] }
                let count = max(1, Int(800 * part.duration / max(doc.duration, 0.01)))
                return (0..<count).map { part.peaks[$0 * part.peaks.count / count] }
            }
        }
    }
}
