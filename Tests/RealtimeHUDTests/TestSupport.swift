import AVFoundation
import Foundation
@testable import RealtimeHUD

enum TestSupport {
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RealtimeHUDTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func sineBuffer(seconds: Double, amplitude: Float = 0.3) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(seconds * speechFormat.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: speechFormat, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for index in 0..<Int(frames) {
            samples[index] = amplitude * sin(Float(index) * 0.1)
        }
        return buffer
    }

    static func duration(of url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.fileFormat.sampleRate
    }

    static func fileSize(_ url: URL) throws -> Int64 {
        try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64 ?? 0
    }
}
