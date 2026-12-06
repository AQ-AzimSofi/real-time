import AVFoundation

/// Writes one source's 16 kHz mono audio to an AAC .m4a file next to the transcript.
final class AudioRecorder {
    let url: URL
    private let queue = DispatchQueue(label: "realtimehud.audio-recorder")
    private var file: AVAudioFile?

    init(url: URL) throws {
        self.url = url
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: speechFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        queue.async { [self] in
            try? file?.write(from: buffer)
        }
    }

    func close() {
        queue.sync {
            file?.close()
            file = nil
        }
    }
}
