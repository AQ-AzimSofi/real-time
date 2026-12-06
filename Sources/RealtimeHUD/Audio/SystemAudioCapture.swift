import AVFoundation
import ScreenCaptureKit

/// Captures everything the Mac plays (Zoom, Meet, Teams, browser tabs) through ScreenCaptureKit, minus this app's own audio.
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let resampler = Resampler()
    private let queue = DispatchQueue(label: "realtimehud.system-audio")
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var running = false
    var onError: ((Error) -> Void)?
    var onRestart: ((String) -> Void)?

    func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        self.onBuffer = onBuffer
        running = true
        try await startStream()
    }

    private func startStream() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let builtIn = content.displays.first { CGDisplayIsBuiltin($0.displayID) != 0 }
        guard let display = builtIn ?? content.displays.first else { throw CaptureError.noDisplay }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 1
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        running = false
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        guard let pcm = sampleBuffer.pcmBuffer else { return }
        guard let converted = resampler.convert(pcm) else { return }
        onBuffer?(converted)
    }

    /// Display changes (a monitor plugged in or out) or audio route changes can stop the stream.
    /// It is restarted on whichever display is now available, retrying for up to 10 seconds.
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DebugLog.write("system audio stopped: \(error.localizedDescription)")
        self.stream = nil
        guard running else { return }
        Task { await restart(attempt: 1, cause: error) }
    }

    private func restart(attempt: Int, cause: Error) async {
        guard running else { return }
        do {
            try await startStream()
            DebugLog.write("system audio restarted (attempt \(attempt))")
            onRestart?("Mac audio capture restarted")
        } catch {
            guard attempt < 10 else {
                onError?(cause)
                return
            }
            try? await Task.sleep(for: .seconds(1))
            await restart(attempt: attempt + 1, cause: cause)
        }
    }

    enum CaptureError: LocalizedError {
        case noDisplay
        var errorDescription: String? { "No display found for system audio capture" }
    }
}

private extension CMSampleBuffer {
    var pcmBuffer: AVAudioPCMBuffer? {
        guard let description = formatDescription,
              let asbd = description.audioStreamBasicDescription else { return nil }
        var streamDescription = asbd
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else { return nil }
        let frames = AVAudioFrameCount(numSamples)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            self, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return buffer
    }
}
