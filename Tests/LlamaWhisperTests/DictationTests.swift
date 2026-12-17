import AppKit
import Testing
import LlamaCore
@testable import LlamaWhisper

@Test @MainActor func smallMeterShowsRealAudioAndStaysOnDisplay() {
    let size = DictationHUD.size
    #expect(size.width <= 36 && size.height <= 24)
    let silent = HUDMeter.heights([])
    #expect(silent == HUDMeter.heights([0, 0, 0, 0, 0]))
    let speech = HUDMeter.heights([0, 0, 0.25, 0.01, 0.05])
    #expect(speech[2] > speech[3] && speech[3] > silent[3])
    #expect(speech.allSatisfy { $0 < size.height })
    let display = CGRect(x: -1024, y: 40, width: 1024, height: 740)
    let caret = CGRect(x: -500, y: 300, width: 0, height: 16)
    let meter = DictationHUD.frame(beside: caret, size: size, visible: display)
    #expect(meter.maxX == caret.minX - 5 && meter.midY == caret.midY)
    let edge = CGRect(x: -3, y: 40, width: 0, height: 16)
    let left = DictationHUD.frame(beside: edge, size: size, visible: display)
    #expect(left.maxX < edge.minX && display.contains(left))
}

@Test @MainActor func meterStaysNearTheLeftEdgeOfAChatBox() {
    let screen = CGRect(x: 0, y: 40, width: 1440, height: 840)
    let size = DictationHUD.size
    let box = CGRect(x: 220, y: 102, width: 980, height: 60)
    let meter = DictationHUD.frame(beside: box, size: size, visible: screen)
    #expect(meter.maxX == box.minX - 5 && meter.midY == box.midY)
    for y: CGFloat in [40, 150, 820] {
        let wide = CGRect(x: 10, y: y, width: 1420, height: 60)
        let edge = DictationHUD.frame(beside: wide, size: size, visible: screen)
        #expect(screen.contains(edge) && !edge.intersects(wide))
        #expect(edge.minX == wide.minX)
    }
}

@Test @MainActor func pasteStaysInTheSelectedEditor() {
    #expect(PasteTarget.matches(sameApp: true, secure: false, sameWindow: true, sameField: nil))
    #expect(PasteTarget.matches(sameApp: true, secure: false, sameWindow: nil, sameField: true))
    #expect(!PasteTarget.matches(sameApp: false, secure: false, sameWindow: true, sameField: true))
    #expect(!PasteTarget.matches(sameApp: true, secure: false, sameWindow: false, sameField: true))
    #expect(!PasteTarget.matches(sameApp: true, secure: false, sameWindow: true, sameField: false))
    #expect(!PasteTarget.matches(sameApp: true, secure: true, sameWindow: true, sameField: true))
    #expect(!PasteTarget.matches(sameApp: true, secure: false, sameWindow: nil, sameField: nil))
}

@Test @MainActor func pasteRestoresClipboardUnlessUserCopiedSomethingElse() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("Original", forType: .string)
    let clipboard = PasteClipboard(board: board)
    let paste = { (text: String) in clipboard.withText(text) { board.string(forType: .string) == text } }
    #expect(paste("One"))
    #expect(paste("Two"))
    clipboard.restore()
    #expect(board.string(forType: .string) == "Original")
    #expect(paste("Three"))
    board.clearContents()
    board.setString("New copy", forType: .string)
    clipboard.restore()
    #expect(board.string(forType: .string) == "New copy")
    let before = board.changeCount
    #expect(!clipboard.withText("Moved", validate: { false }) { true })
    #expect(board.changeCount == before)
    #expect(!clipboard.withText("Cancelled") { false })
    #expect(board.string(forType: .string) == "New copy")
}

@Test @MainActor func dictationReplacesJustTheSelection() async throws {
    let text: String
    if let path = ProcessInfo.processInfo.environment["LLAMA_DICTATION_FIXTURE"] {
        let output = try await SpeechEngine().transcribe(URL(fileURLWithPath: path), options: .init(model: .parakeet))
        text = output.revision.passages.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        try #require(!text.isEmpty)
    } else {
        text = "Dictated text"
    }
    _ = NSApplication.shared
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 120))
    editor.isRichText = false
    editor.string = "Before [selected] after"
    editor.setSelectedRange(NSRange(location: 7, length: 10))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = PasteClipboard(board: board)
    let pasted = clipboard.withText(text) { editor.readSelection(from: board, type: .string) }
    #expect(pasted)
    #expect(editor.string == "Before " + text + " after")
    clipboard.restore()
}

@Test @MainActor func setupIsSkippableAndShownOnlyOnce() {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let studio = Studio(root: root, defaults: defaults)
    studio.offerSetup()
    #expect(studio.dialog == nil)
    studio.loading = false
    studio.navigate(.recording)
    studio.offerSetup()
    #expect(studio.dialog == nil)
    studio.goHome()
    studio.offerSetup()
    #expect(studio.dialog?.id == "setup")
    studio.finishSetup()
    #expect(studio.dialog == nil)
    let reopened = Studio(root: root, defaults: defaults)
    reopened.loading = false
    reopened.offerSetup()
    #expect(reopened.dialog == nil)
    #expect(reopened.shortcut == .off)
    #expect(Set(MacPermission.allCases.map(\.settingsURL)).count == 3)
    #expect(MacPermission.allCases.allSatisfy { $0.settingsURL.scheme == "x-apple.systempreferences" })
}
