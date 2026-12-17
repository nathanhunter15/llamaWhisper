import SwiftUI
import LlamaCore

struct DictationPreview: View {
    let studio: Studio

    var body: some View {
        let items = studio.pickedDictations
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Glyph("xmark", "Clear selection", size: 12) { studio.show(studio.selected) }
                    .keyboardShortcut(.cancelAction)
                Text("\(items.count) selected").fontWeight(.medium)
                Spacer()
                Glyph("trash", "Move selected dictations to Trash") { studio.confirmingTrash = studio.historyIDs }
                    .disabled(!studio.canTrashSelection)
                Button { Task { await studio.groupSelection() } } label: {
                    Label(studio.groupingIDs.isEmpty ? "Group" : "Grouping…", systemImage: "square.stack")
                }
                .buttonStyle(SolidButton()).disabled(!studio.canGroup)
                .help("Create a recording with a section for each dictation. Keep the originals in Dictations.")
            }
            .padding(.horizontal, 22).frame(height: 58)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { doc in
                        if doc.id != items.first?.id { Divider().padding(.vertical, 22) }
                        HStack {
                            Text(doc.created.formatted(date: .abbreviated, time: .standard))
                            Spacer()
                            Text(clockText(doc.duration)).monospacedDigit()
                        }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 8)
                        if doc.busy || doc.duration <= 0 {
                            Text(doc.busy ? "Still processing" : "No audio available").foregroundStyle(.secondary)
                        } else {
                            Text(doc.text.isEmpty ? "No transcript" : doc.text)
                                .font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 46).padding(.top, 28).padding(.bottom, 64)
                .frame(maxWidth: .infinity)
            }
        }
        .alert("Move \(studio.confirmingTrash.count) dictations to the Trash?",
               isPresented: Binding(get: { !studio.confirmingTrash.isEmpty },
                                    set: { if !$0 { studio.confirmingTrash = [] } }),
               presenting: studio.confirmingTrash) { ids in
            Button("Move to Trash", role: .destructive) { studio.moveToTrash(ids) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This includes their audio and transcripts. Grouped recordings will stay in your library.") }
    }
}
