import SwiftUI
import LlamaCore
import UniformTypeIdentifiers

struct ExportView: View {
    let studio: Studio
    let docID: UUID
    let parts: Set<UUID>
    @State private var format: ExportFormat = .txt
    @State private var names = true
    @State private var times = false
    @State private var headings = false
    @State private var audio = false
    @State private var preview = ""
    @State private var saving = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    private var doc: Document? { studio.documents.first { $0.id == docID } }
    private var chapters: [Chapter] {
        doc?.chapters.filter { (parts.isEmpty || parts.contains($0.id)) && $0.duration > 0 && $0.state != .recording } ?? []
    }
    func refresh() {
        preview = doc?.rendered(format, selection: parts, names: names, timestamps: times, headings: headings) ?? ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Export").font(.title2.weight(.semibold))
                Spacer()
                Picker("Content", selection: $audio) {
                    Text("Transcript").tag(false)
                    Text("Audio").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
            }
            if audio {
                Text("WAV · \(clockText(chapters.reduce(0) { $0 + $1.duration }))").foregroundStyle(.secondary)
            } else {
                Picker("Format", selection: $format) {
                    ForEach(ExportFormat.allCases, id: \.self) { item in Text(item.label).tag(item) }
                }.fixedSize()
                HStack(spacing: 15) {
                    if doc?.participants.isEmpty == false { Toggle("Speakers", isOn: $names) }
                    if format == .txt || format == .md { Toggle("Timestamps", isOn: $times) }
                    if format == .txt && chapters.count > 1 { Toggle("Section titles", isOn: $headings) }
                }
                TextEditor(text: $preview).font(.body).scrollContentBackground(.hidden)
                    .padding(10).frame(height: 230).background(Color.paper, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline))
            }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if !audio {
                    Button("Copy") { PasteTarget.copy(preview); dismiss(); studio.flash("Copied") }.disabled(preview.isEmpty)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save…") { save() }.keyboardShortcut(.defaultAction).disabled(audio ? chapters.isEmpty : preview.isEmpty)
            }
        }.padding(24).frame(width: 540).disabled(saving)
            .onAppear { refresh() }
            .onChange(of: format) { _, _ in refresh() }
            .onChange(of: [names, times, headings]) { _, _ in refresh() }
    }
    func save() {
        guard let doc else { return }
        let panel = NSSavePanel()
        let ext = audio ? "wav" : format.rawValue
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        let name = String(doc.displayName.prefix(90)).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = (name.isEmpty ? "Recording" : name) + "." + ext
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                if audio {
                    let files = chapters.map { studio.library.audio(docID, $0.id) }
                    try await Task.detached {
                        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
                        defer { try? FileManager.default.removeItem(at: tmp) }
                        try AudioFiles.concatenate(files, to: tmp)
                        if FileManager.default.fileExists(atPath: url.path) {
                            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
                        } else { try FileManager.default.moveItem(at: tmp, to: url) }
                    }.value
                } else { try preview.write(to: url, atomically: true, encoding: .utf8) }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
