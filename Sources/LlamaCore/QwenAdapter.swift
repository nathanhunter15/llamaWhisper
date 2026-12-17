import Foundation
import CoreML

extension QwenRecognizer {
    convenience init(directory: URL) throws {
        let config = try QwenModelConfiguration(contentsOf: directory.appendingPathComponent(CoreMLQwenEngine.configurationName))
        let vocabulary = try QwenVocabulary(contentsOf: directory.appendingPathComponent(CoreMLQwenEngine.vocabularyName),
                                             skipping: Set(config.skippedTokenIds))
        let engine = try CoreMLQwenEngine(directory: directory, configuration: config,
                                         encoderComputeUnits: .cpuAndGPU, decoderComputeUnits: .cpuAndGPU)
        self.init(engine: engine, vocabulary: vocabulary, prefill: nil)
    }
}
