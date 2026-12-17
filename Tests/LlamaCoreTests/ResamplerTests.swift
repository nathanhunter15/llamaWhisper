import AVFoundation
import Testing
@testable import LlamaCore

@Test func resamplerPreservesTimingAcrossLargeUnevenBuffers() throws {
    let resampler = Resampler()
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
    var total = 0, written = 0
    for count in [8192, 5842, 8192, 8191, 2577, 228, 480, 8192] {
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        pcm.frameLength = pcm.frameCapacity
        for channel in 0..<2 {
            pcm.floatChannelData![channel].update(repeating: 0.25, count: count)
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
            presentationTimeStamp: CMTime(value: Int64(total), timescale: 48000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let created = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil,
            dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
            sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        try #require(created == noErr)
        let input = try #require(sample)
        let attached = CMSampleBufferSetDataBufferFromAudioBufferList(input, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
        try #require(attached == noErr)
        try #require(CMSampleBufferSetDataReady(input) == noErr)
        let samples = try resampler.convert(input)
        total += count
        written += samples.count
        #expect(abs(3 * written - total) <= 3)
        #expect(samples.contains { $0 > 6000 })
    }
}
