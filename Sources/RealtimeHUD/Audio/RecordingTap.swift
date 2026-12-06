import AVFoundation

/// Thread-safe slot the capture callbacks write through, so a recording can start or stop mid-session.
final class RecordingTap {
    private let lock = NSLock()
    private var recording: MeetingRecording?

    var current: MeetingRecording? {
        get { lock.withLock { recording } }
        set { lock.withLock { recording = newValue } }
    }

    func write(_ buffer: AVAudioPCMBuffer, from speaker: Speaker) {
        current?.write(buffer, from: speaker)
    }
}
