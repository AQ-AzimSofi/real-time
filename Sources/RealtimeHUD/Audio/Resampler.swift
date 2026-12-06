import AVFoundation

enum Speaker: String {
    case me
    case them

    var label: String {
        switch self {
        case .me: return "自分"
        case .them: return "相手"
        }
    }
}

let speechFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

/// Converts arbitrary buffers into a fixed target format; defaults to 16 kHz mono Float32, the format every transcriber consumes.
final class Resampler {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?

    init(target: AVAudioFormat = speechFormat) {
        self.target = target
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if sourceFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            sourceFormat = buffer.format
        }
        guard let converter else { return nil }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }

        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}

extension AVAudioPCMBuffer {
    var int16LittleEndianData: Data {
        guard let samples = floatChannelData?[0] else { return Data() }
        let count = Int(frameLength)
        var data = Data(count: count * 2)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: Int16.self)
            for index in 0..<count {
                let clamped = max(-1, min(1, samples[index]))
                out[index] = Int16(clamped * Float(Int16.max)).littleEndian
            }
        }
        return data
    }
}
