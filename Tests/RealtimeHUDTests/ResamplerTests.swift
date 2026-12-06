import AVFoundation
import Testing
@testable import RealtimeHUD

struct ResamplerTests {
    @Test func stereo48kBecomesMono16kWithOneThirdOfTheFrames() throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
        let resampler = Resampler()
        var totalFrames = 0
        for _ in 0..<10 {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
            buffer.frameLength = 4_800
            for channel in 0..<2 {
                for index in 0..<4_800 { buffer.floatChannelData![channel][index] = 0.25 * sin(Float(index) * 0.05) }
            }
            let converted = try #require(resampler.convert(buffer))
            #expect(converted.format.sampleRate == 16_000)
            #expect(converted.format.channelCount == 1)
            totalFrames += Int(converted.frameLength)
        }

        // One second in; the converter holds back a few hundred frames of filter latency.
        #expect((15_000...16_000).contains(totalFrames), "got \(totalFrames)")
    }

    @Test func conversionKeepsWorkingAcrossConsecutiveBuffers() throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
        let resampler = Resampler()
        for _ in 0..<3 {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800)!
            buffer.frameLength = 4_800
            #expect(resampler.convert(buffer) != nil)
        }
    }

    @Test func int16ConversionClampsOutOfRangeSamples() {
        let buffer = AVAudioPCMBuffer(pcmFormat: speechFormat, frameCapacity: 4)!
        buffer.frameLength = 4
        let samples = buffer.floatChannelData![0]
        samples[0] = 2.0
        samples[1] = -2.0
        samples[2] = 0.5
        samples[3] = 0

        let values = buffer.int16LittleEndianData.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)).map { Int16(littleEndian: $0) } }

        #expect(values == [Int16.max, -Int16.max, 16_383, 0])
    }

    @Test func int16DataIsTwoBytesPerFrame() {
        #expect(TestSupport.sineBuffer(seconds: 0.5).int16LittleEndianData.count == 8_000 * 2)
    }
}
