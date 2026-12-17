import Foundation
import CryptoKit

public struct AppError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = message }
}

enum SpeechRecognitionError: LocalizedError {
    case invalidAudio(String), invalidResult(String), missingAssets(String)
    var errorDescription: String? {
        switch self {
        case .invalidAudio(let s), .invalidResult(let s), .missingAssets(let s): return s
        }
    }
}

public enum SpeechModel: String, CaseIterable, Identifiable, Codable, Sendable {
    case parakeet, turbo, qwen, english, large, base, speakers
    public var id: String { rawValue }
    public static let transcribers = allCases.filter { $0 != .speakers }
    public var name: String {
        switch self {
        case .parakeet: return "Parakeet v3"
        case .english: return "Parakeet v2"
        case .turbo: return "Whisper large-v3 Turbo"
        case .large: return "Whisper large-v3"
        case .base: return "Whisper base"
        case .qwen: return "Qwen3-ASR 1.7B"
        case .speakers: return "Speaker recognition"
        }
    }
    public var detail: String {
        switch self {
        case .parakeet: return "English and 24 other European languages"
        case .english: return "English only"
        case .turbo: return "Multilingual, with word timings"
        case .large: return "Full-size multilingual Whisper"
        case .base: return "Small multilingual download"
        case .qwen: return "Includes Malay and Mandarin. Section timings only."
        case .speakers: return "Separates voices in recordings"
        }
    }
    public var source: URL { URL(string: assets[0].remote.components(separatedBy: "/resolve/")[0])! }
    public var byteCount: Int64 { assets.reduce(0) { $0 + $1.size } }
    public var sizeLabel: String { ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file) }
}

struct ModelFile: Sendable {
    let remote: String
    let path: String
    let size: Int64
    let digest: String
    init(_ remote: String, _ path: String, _ size: Int64, _ digest: String) {
        self.remote = remote; self.path = path; self.size = size; self.digest = digest
    }
    func matches(_ url: URL) throws -> Bool {
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(size) else { return false }
        // Hub metadata supplies SHA-256 for LFS assets and a Git blob ID for smaller files.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var sha = SHA256()
        var git = Insecure.SHA1()
        if digest.count == 40 { git.update(data: Data("blob \(size)\0".utf8)) }
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            if digest.count == 40 { git.update(data: data) } else { sha.update(data: data) }
        }
        let bytes = digest.count == 40 ? Array(git.finalize()) : Array(sha.finalize())
        return bytes.map { String(format: "%02x", $0) }.joined() == digest
    }
}

private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let update: @Sendable (Int64) -> Void
    init(_ update: @escaping @Sendable (Int64) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(totalBytesWritten)
    }
}

public struct ModelStore: Sendable {
    public static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("llamaWhisper", isDirectory: true)
    }
    public let root: URL
    public init(root: URL = ModelStore.home.appendingPathComponent("Models")) { self.root = root }
    public func folder(_ model: SpeechModel) -> URL { root.appendingPathComponent(model.rawValue) }
    private func stamp(_ model: SpeechModel) -> URL { folder(model).appendingPathComponent(".verified") }
    private func fingerprint(_ model: SpeechModel) -> Data {
        Data(SHA256.hash(data: Data(model.assets.map { $0.path + $0.digest }.joined().utf8)))
    }
    public func installed(_ model: SpeechModel) -> Bool {
        guard (try? Data(contentsOf: stamp(model))) == fingerprint(model) else { return false }
        let dir = folder(model)
        return model.assets.allSatisfy {
            (try? dir.appendingPathComponent($0.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int($0.size)
        }
    }
    public func remove(_ model: SpeechModel) throws {
        let path = folder(model)
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
    }
    public func install(_ model: SpeechModel, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let dir = folder(model)
        let files = model.assets.sorted { $0.size > $1.size }
        let total = Double(model.byteCount)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 7200
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var completed: Int64 = 0
        for asset in files {
            try Task.checkCancellation()
            let dest = dir.appendingPathComponent(asset.path)
            if try !asset.matches(dest) {
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                let base = completed
                let delegate = ProgressDelegate { written in
                    progress(min(0.999, Double(base + written) / total))
                }
                for attempt in 0...2 {
                    do {
                        let (temp, response) = try await session.download(from: URL(string: asset.remote)!, delegate: delegate)
                        defer { try? FileManager.default.removeItem(at: temp) }
                        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                            throw AppError("The model server returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).")
                        }
                        guard try asset.matches(temp) else { throw AppError("The file failed verification.") }
                        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                        try FileManager.default.moveItem(at: temp, to: dest)
                        break
                    } catch {
                        try Task.checkCancellation()
                        guard attempt < 2 else { throw AppError("Couldn’t download \(asset.path). \(error.localizedDescription)") }
                        try await Task.sleep(for: .seconds(attempt + 1))
                    }
                }
            }
            completed += asset.size
            progress(Double(completed) / total)
        }
        try fingerprint(model).write(to: stamp(model), options: .atomic)
    }
}
