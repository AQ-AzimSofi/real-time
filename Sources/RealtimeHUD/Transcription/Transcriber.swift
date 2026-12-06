import AVFoundation

enum TranscriptEvent {
    case partial(String)
    case final(String)
    case status(String)
    case error(String)
}

protocol Transcriber: AnyObject {
    var onEvent: ((TranscriptEvent) -> Void)? { get set }
    func start() async throws
    /// Takes 16 kHz mono Float32 buffers (see `speechFormat`). Safe to call from any thread.
    func append(_ buffer: AVAudioPCMBuffer)
    func stop() async
}
