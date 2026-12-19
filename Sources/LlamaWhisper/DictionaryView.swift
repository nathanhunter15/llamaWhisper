import SwiftUI
import LlamaCore

struct DictionaryView: View {
    let studio: Studio
    let selection: String?
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?
    @State private var preferred = ""
    @State private var variants = ""
    @State private var editing: UUID?
    @State private var removing: Spelling?
    @State private var search = ""
    @FocusState private var focused: Bool

    init(studio: Studio, selection: String? = nil) {
        self.studio = studio
        self.selection = selection
        if let selection, let match = studio.spellings.first(where: {
            $0.keys.contains(Spelling.clean(selection).lowercased())
        }) {
            _editing = State(initialValue: match.id)
            _preferred = State(initialValue: match.preferred)
            _variants = State(initialValue: match.variants.joined(separator: ", "))
        } else {
            _variants = State(initialValue: selection ?? "")
        }
    }

    private var suggestions: [String] {
        let known = Set(studio.spellings.flatMap(\.keys))
        var seen = known
        return studio.voices.map { Spelling.clean($0.name) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if selection != nil {
                HStack {
                    Text(editing == nil ? "Add to Dictionary" : "Edit spelling").font(.title2.bold())
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            HStack {
                TextField("Preferred spelling", text: $preferred)
                    .focused($focused).onSubmit(save)
                if editing != nil { Button("Cancel") { reset() } }
                Button(editing == nil ? "Add" : "Save", action: save)
                    .buttonStyle(.borderedProminent).disabled(Spelling.clean(preferred).isEmpty)
            }.controlSize(.large)
            TextField("Other spellings, separated by commas (optional)", text: $variants)
                .onSubmit(save)
            if let issue {
                Text(issue).foregroundStyle(.orange).font(.callout)
            } else {
                Text("Matches whole words in new dictations and transcripts.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            let names = suggestions
            if !names.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        Text("From People").foregroundStyle(.secondary)
                        ForEach(names, id: \.self) { name in
                            Button { preferred = name; focused = true } label: {
                                Label(name, systemImage: "plus")
                            }.disabled(editing != nil)
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if studio.spellings.count > 6 || !search.isEmpty {
                TextField("Search words and spellings", text: $search)
                    .textFieldStyle(.roundedBorder)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if studio.spellings.isEmpty {
                        Text("Your saved words will appear here.").foregroundStyle(.secondary).padding(.vertical)
                    }
                    ForEach(studio.spellings.filter { entry in
                        search.isEmpty || entry.forms.contains { $0.localizedCaseInsensitiveContains(search) }
                    }) { entry in
                        HStack {
                            Button {
                                editing = entry.id
                                preferred = entry.preferred
                                variants = entry.variants.joined(separator: ", ")
                                focused = true
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.preferred).fontWeight(.medium)
                                    if !entry.variants.isEmpty {
                                        Text(entry.variants.joined(separator: ", ")).foregroundStyle(.secondary).font(.callout)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Edit spelling")
                            Button { removing = entry } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove word")
                        }.padding(.vertical, 9)
                        Divider()
                    }
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, 24).padding(.vertical, 16)
        .onAppear { focused = true }
        .alert("Remove “\(removing?.preferred ?? "")”?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { entry in
            Button("Remove", role: .destructive) {
                studio.spellings.removeAll { $0.id == entry.id }
                if editing == entry.id { reset() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func reset() {
        preferred = ""; variants = ""; editing = nil; issue = nil; focused = true
    }
    private func save() {
        let name = Spelling.clean(preferred)
        guard !name.isEmpty else { focused = true; return }
        let existing = studio.spellings.first { $0.preferred.lowercased() == name.lowercased() }
        let id = editing ?? existing?.id ?? UUID()
        let aliases = (editing == nil ? existing?.variants ?? [] : []) + variants.components(separatedBy: ",")
        let entry = Spelling(name, variants: aliases, id: id)
        let keys = entry.keys
        if let other = studio.spellings.first(where: { $0.id != id && !$0.keys.isDisjoint(with: keys) }) {
            issue = "A spelling already belongs to “\(other.preferred)”. Edit that entry first."
            return
        }
        if let index = studio.spellings.firstIndex(where: { $0.id == id }) {
            studio.spellings[index] = entry
        } else {
            studio.spellings.insert(entry, at: 0)
        }
        search = ""
        reset()
        if selection != nil { dismiss() }
    }
}
