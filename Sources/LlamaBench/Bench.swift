import LlamaCore
import Foundation

@main
struct Bench {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
    static func run() async throws {
        let store = ProcessInfo.processInfo.environment["LLAMA_BENCH_MODELS"].map {
            ModelStore(root: URL(fileURLWithPath: $0))
        } ?? ModelStore()
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            print("""
            llama-bench list
            llama-bench install parakeet speakers turbo qwen
            llama-bench compare FILE [--speakers] [--count N] [--reference FILE.txt] [parakeet turbo qwen]
            """)
            return
        }
        args.removeFirst()
        if command == "list" {
            for model in SpeechModel.allCases {
                print(model.id, model.name, model.sizeLabel, store.installed(model) ? "installed" : "")
            }
            return
        }
        if command == "install" {
            for key in args {
                guard let m = SpeechModel(rawValue: key) else { throw AppError("Unknown model \(key)") }
                print("Verifying \(m.name) (\(m.sizeLabel))")
                try await store.install(m)
            }
            return
        }
        guard command == "compare", !args.isEmpty else { throw AppError("Run llama-bench without arguments for usage.") }
        let source = URL(fileURLWithPath: args.removeFirst())
        var count: Int?
        if let i = args.firstIndex(of: "--count") {
            guard i + 1 < args.count, let n = Int(args[i + 1]), (1...20).contains(n) else { throw AppError("Provide a speaker count from 1 to 20.") }
            count = n
            args.removeSubrange(i...i+1)
        }
        let separated = args.contains("--speakers") || count != nil
        args.removeAll { $0 == "--speakers" }
        var reference: String?
        if let i = args.firstIndex(of: "--reference") {
            guard i + 1 < args.count else { throw AppError("Provide the reference text file.") }
            reference = try String(contentsOfFile: args[i+1], encoding: .utf8)
            args.removeSubrange(i...i+1)
        }
        let models = try args.map { key -> SpeechModel in
            guard let m = SpeechModel(rawValue: key), m != .speakers else { throw AppError("Unknown model \(key)") }
            return m
        }
        let chosen = models.isEmpty ? SpeechModel.transcribers.filter(store.installed) : models
        guard !chosen.isEmpty else { throw AppError("Install a model first.") }
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        let details = try await AudioFiles.convert(source, to: wav)
        print(String(format: "%.2f seconds of audio", details.duration))
        var failures = 0
        let engine = SpeechEngine(store: store)
        for model in chosen {
            do {
                print("\n\(model.name)")
                fflush(stdout)
                let start = ProcessInfo.processInfo.systemUptime
                let output = try await engine.transcribe(wav, options: SpeechOptions(model: model, separate: separated, speakerCount: count))
                let dt = ProcessInfo.processInfo.systemUptime - start
                print(String(format: "%.2f seconds including loading, %.1f× real time", dt, details.duration / dt))
                if let note = output.revision.note { print(note); failures += 1 }
                if let reference, let wer = errorRate(reference, output.revision.text) {
                    print(String(format: "Word error rate %.1f%%", wer * 100))
                }
                for row in output.revision.passages {
                    print(clockText(row.start), row.speaker ?? "", row.text)
                }
                if separated { print("\(output.embeddings.count) speaker profiles") }
            } catch {
                print(error.localizedDescription)
                failures += 1
            }
        }
        if failures > 0 { throw AppError("\(failures) comparison(s) had errors.") }
    }

    static func errorRate(_ expected: String, _ result: String) -> Double? {
        func words(_ text: String) -> [Substring] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }
        }
        let a = words(expected), b = words(result)
        guard !a.isEmpty else { return nil }
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1]
            for (j, y) in b.enumerated() {
                current.append(min(current[j] + 1, previous[j + 1] + 1, previous[j] + (x == y ? 0 : 1)))
            }
            previous = current
        }
        return Double(previous.last!) / Double(a.count)
    }
}
