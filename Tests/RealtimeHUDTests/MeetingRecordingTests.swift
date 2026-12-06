import Foundation
import Testing
@testable import RealtimeHUD

struct MeetingRecordingTests {
    @Test func finishMixesBothSpeakersAndDeletesRawFolder() async throws {
        let directory = try TestSupport.temporaryDirectory()
        let recording = try MeetingRecording(directory: directory)
        recording.write(TestSupport.sineBuffer(seconds: 2), from: .me)
        recording.write(TestSupport.sineBuffer(seconds: 2), from: .them)

        let output = try await recording.finish()

        #expect(output == recording.outputURL)
        #expect(FileManager.default.fileExists(atPath: output.path))
        #expect(abs(try TestSupport.duration(of: output) - 2) < 0.2)
        #expect(!FileManager.default.fileExists(atPath: recording.folder.path))
    }

    @Test func outputIsAsLongAsTheLongestTrack() async throws {
        let directory = try TestSupport.temporaryDirectory()
        let recording = try MeetingRecording(directory: directory)
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        recording.write(TestSupport.sineBuffer(seconds: 3), from: .them)

        let output = try await recording.finish()

        #expect(abs(try TestSupport.duration(of: output) - 3) < 0.2)
    }

    @Test func totalBytesCountsBothTracks() throws {
        let directory = try TestSupport.temporaryDirectory()
        let recording = try MeetingRecording(directory: directory)
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .them)

        #expect(recording.totalBytes == 2 * 16_000 * 2)
    }

    @Test func stalledSourceIsPaddedWithSilenceToStayAligned() throws {
        let directory = try TestSupport.temporaryDirectory()
        let recording = try MeetingRecording(directory: directory, startedAt: Date().addingTimeInterval(-10))
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        _ = recording.totalBytes

        let meTrack = recording.folder.appendingPathComponent("me.pcm")
        let seconds = Double(try TestSupport.fileSize(meTrack)) / 32_000
        #expect(abs(seconds - 10) < 0.2)
    }

    @Test func gapWithinToleranceIsNotPadded() throws {
        let directory = try TestSupport.temporaryDirectory()
        let recording = try MeetingRecording(directory: directory)
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .me)

        #expect(recording.totalBytes == 2 * 16_000 * 2)
    }

    @Test func recoverLeftoversFinalizesFoldersCreatedBeforeLaunch() async throws {
        let directory = try TestSupport.temporaryDirectory()
        let crashed = try MeetingRecording(directory: directory)
        crashed.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        crashed.write(TestSupport.sineBuffer(seconds: 1), from: .them)
        _ = crashed.totalBytes

        let recovered = await MeetingRecording.recoverLeftovers(in: directory, createdBefore: Date().addingTimeInterval(60))

        #expect(recovered == [crashed.outputURL])
        #expect(FileManager.default.fileExists(atPath: crashed.outputURL.path))
        #expect(!FileManager.default.fileExists(atPath: crashed.folder.path))
    }

    @Test func recoverLeftoversIgnoresFoldersNewerThanLaunch() async throws {
        let directory = try TestSupport.temporaryDirectory()
        let running = try MeetingRecording(directory: directory)
        running.write(TestSupport.sineBuffer(seconds: 1), from: .me)

        let recovered = await MeetingRecording.recoverLeftovers(in: directory, createdBefore: Date().addingTimeInterval(-60))

        #expect(recovered.isEmpty)
        #expect(FileManager.default.fileExists(atPath: running.folder.path))
        #expect(!FileManager.default.fileExists(atPath: running.outputURL.path))
    }

    @Test func verifyRejectsAMixShorterThanTheRawAudio() async throws {
        let directory = try TestSupport.temporaryDirectory()
        let short = try MeetingRecording(directory: directory, startedAt: Date().addingTimeInterval(-100))
        short.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        let shortOutput = try await short.finish()

        let long = try MeetingRecording(directory: directory, startedAt: Date())
        long.write(TestSupport.sineBuffer(seconds: 5), from: .me)

        #expect(throws: MeetingRecording.RecordingError.self) {
            try MeetingRecording.verify(shortOutput, againstFolder: long.folder)
        }
    }

    @Test func failedFinalizeKeepsRawFiles() async throws {
        let directory = try TestSupport.temporaryDirectory()
        let recording = try MeetingRecording(directory: directory)
        recording.write(TestSupport.sineBuffer(seconds: 1), from: .me)
        _ = recording.totalBytes
        let unwritable = directory.appendingPathComponent("missing/out.m4a")

        await #expect(throws: (any Error).self) {
            try await MeetingRecording.finalize(folder: recording.folder, outputURL: unwritable)
        }

        let track = recording.folder.appendingPathComponent("me.pcm")
        #expect(try TestSupport.fileSize(track) == 32_000)
    }
}
