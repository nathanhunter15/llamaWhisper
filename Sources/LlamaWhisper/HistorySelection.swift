import AppKit
import LlamaCore

extension Studio {
    func resetHistorySelection() {
        historyIDs = Set([selected].compactMap { $0 })
        rangeAnchor = selected
    }

    func clickHistory(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        guard tab == .dictation, !modifiers.intersection([.command, .shift]).isEmpty else {
            show(id)
            return
        }
        let order = visible.map(\.id)
        guard let end = order.firstIndex(of: id) else { return }
        var ids = historyIDs.intersection(order)
        if modifiers.contains(.shift), let rangeAnchor, let start = order.firstIndex(of: rangeAnchor) {
            let range = order[min(start, end)...max(start, end)]
            ids = modifiers.contains(.command) ? ids.union(range) : Set(range)
        } else {
            if modifiers.contains(.command), ids.contains(id) { ids.remove(id) }
            else { ids.insert(id) }
            rangeAnchor = ids.contains(id) ? id : order.first(where: ids.contains)
        }
        historyIDs = ids
        if ids.count > 1 { player.stop() }
        focusHistory(ids.contains(id) ? id : order.first(where: ids.contains))
    }

    var pickedDictations: [Document] {
        visible.filter { historyIDs.contains($0.id) && $0.kind == .dictation }.reversed()
    }

    func available(_ doc: Document) -> Bool {
        !doc.busy && doc.id != recorder?.document && doc.id != quickJob?.doc && !groupingIDs.contains(doc.id)
    }

    var canTrashSelection: Bool {
        let items = pickedDictations
        return items.count >= 2 && items.count == historyIDs.count && items.allSatisfy { available($0) }
    }

    var canGroup: Bool {
        groupingIDs.isEmpty && canTrashSelection && pickedDictations.allSatisfy { $0.duration > 0 }
    }

    func groupSelection() async {
        let items = pickedDictations
        guard canGroup else { return }
        groupingIDs = historyIDs
        defer { groupingIDs = [] }
        flush()
        do {
            let recording = try await Task.detached(priority: .userInitiated) { [library] in
                try library.groupDictations(items)
            }.value
            documents.insert(recording, at: 0)
            if historyIDs == groupingIDs && draft == nil { selectDoc(recording) }
            flash("Saved to Recordings")
        } catch { issue(error.localizedDescription) }
    }

    func remove(_ doc: Document) { moveToTrash([doc.id]) }

    func moveToTrash(_ ids: Set<UUID>) {
        let items = documents.filter { ids.contains($0.id) }
        guard !ids.isEmpty, items.count == ids.count, items.allSatisfy({ available($0) }),
              ids.count == 1 || items.allSatisfy({ $0.kind == .dictation })
        else { issue("Wait until the selected items finish processing."); return }
        let previous = selected
        if let previous, ids.contains(previous) { player.stop() }
        var removed = Set<UUID>()
        do {
            for doc in items {
                try library.save(doc)
                try library.trash(doc.id)
                saves.removeValue(forKey: doc.id)?.cancel()
                removed.insert(doc.id)
            }
        } catch {
            issue("Moved \(removed.count) of \(items.count) to the Trash. \(error.localizedDescription)")
        }
        documents.removeAll { removed.contains($0.id) }
        guard !removed.isDisjoint(with: historyIDs) else { return }
        historyIDs.subtract(removed)
        let remaining = visible.first { historyIDs.contains($0.id) }?.id
        if historyIDs.isEmpty { show(visible.first?.id) }
        else {
            rangeAnchor = remaining
            focusHistory(remaining)
        }
    }
}
